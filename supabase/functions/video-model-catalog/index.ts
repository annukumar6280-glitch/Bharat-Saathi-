import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const MH_BASE = "https://api.magichour.ai";
const DEFAULT_USD_INR = 92.2452;
const DEFAULT_USD_PER_CREDIT = 0.0025; // $1 / 400 credits, public credit-pack rate

// Keep the customer-facing fal.ai catalog limited to the three competitively priced endpoints
// selected after comparing current public per-second rates. Other fal endpoints stay hidden.
const LOW_COST_FAL_VIDEO_ALLOWLIST = new Set([
  "heygen/heygen-video/text-to-video",
  "minimax/h3-max-turbo/text-to-video",
  "xai/grok-imagine-video/text-to-video",
]);

function json(data: unknown, status = 200) {
  return new Response(JSON.stringify(data), {
    status,
    headers: { ...cors, "Content-Type": "application/json" },
  });
}
function numEnv(name: string, fallback: number): number {
  const raw = Deno.env.get(name);
  const value = raw ? Number(raw) : fallback;
  return Number.isFinite(value) && value > 0 ? value : fallback;
}
function validDuration(d: unknown): d is number {
  return Number.isInteger(d) && Number(d) >= 1 && Number(d) <= 60;
}
async function mhFetch(path: string, method = "GET", body?: unknown) {
  const key = Deno.env.get("MAGIC_HOUR_API_KEY");
  if (!key) throw new Error("MAGIC_HOUR_API_KEY is not configured in Supabase Edge Function Secrets.");
  const response = await fetch(MH_BASE + path, {
    method,
    headers: {
      "Authorization": `Bearer ${key}`,
      "Accept": "application/json",
      ...(body ? { "Content-Type": "application/json" } : {}),
    },
    ...(body ? { body: JSON.stringify(body) } : {}),
  });
  const payload = await response.json().catch(() => ({}));
  if (!response.ok) {
    const message = typeof payload?.message === "string"
      ? payload.message
      : typeof payload?.error === "string"
        ? payload.error
        : `Magic Hour API returned HTTP ${response.status}.`;
    const error = new Error(message);
    (error as any).status = response.status;
    throw error;
  }
  return payload;
}
function accountUsdPerCredit(account: any): number {
  const override = Deno.env.get("MAGIC_HOUR_USD_PER_CREDIT");
  if (override) {
    const value = Number(override);
    if (Number.isFinite(value) && value > 0) return value;
  }
  const subscription = account?.subscription;
  if (subscription && subscription.status === "active") {
    const tier = String(account?.tier ?? "").toLowerCase();
    const monthlyCredits: Record<string, number> = {
      creator: 15000,
      pro: 25000,
      business: 70000,
    };
    const allocation = monthlyCredits[tier];
    const amount = Number(subscription?.price?.amount);
    const currency = String(subscription?.price?.currency ?? "usd").toLowerCase();
    const interval = String(subscription?.billing_interval ?? "month").toLowerCase();
    if (allocation && Number.isFinite(amount) && amount > 0 && currency === "usd") {
      let netAmount = amount / 100;
      const discount = subscription?.discount;
      if (discount?.amount_off != null && Number.isFinite(Number(discount.amount_off))) netAmount -= Number(discount.amount_off) / 100;
      else if (discount?.percent_off != null && Number.isFinite(Number(discount.percent_off))) netAmount *= 1 - Number(discount.percent_off) / 100;
      const credits = interval === "year" ? allocation * 12 : allocation;
      if (netAmount > 0 && credits > 0) return netAmount / credits;
    }
  }
  return DEFAULT_USD_PER_CREDIT;
}

async function getQuote(modelId: string, duration: number, resolution: string, audio: boolean, tool = "text-to-video") {
  const params = new URLSearchParams({
    tool,
    end_seconds: String(duration),
    model: modelId,
    resolution,
    audio: String(audio),
  });
  const [result, account] = await Promise.all([
    mhFetch(`/v1/estimate/video?${params.toString()}`),
    mhFetch("/v1/account"),
  ]);
  const credits = Number(result?.estimated_credits ?? result?.estimatedCredits);
  if (!Number.isFinite(credits) || credits < 0) {
    throw new Error("Magic Hour did not return a valid credit estimate.");
  }
  const usdPerCredit = accountUsdPerCredit(account);
  const usdInr = numEnv("USD_INR_RATE", DEFAULT_USD_INR);
  const margin = duration * 2;
  const providerCostInr = credits * usdPerCredit * usdInr;
  const finalInr = Math.ceil((providerCostInr + margin) * 100) / 100;
  return {
    credits,
    providerCostInr,
    finalInr,
    amountPaise: Math.ceil(finalInr * 100),
    fxRate: usdInr,
    usdPerCredit,
  };
}
function getGeminiQuote(model: any, duration: number) {
  const usdPerSecond = Number(model.starting_api_price_usd_per_second);
  if (!Number.isFinite(usdPerSecond) || usdPerSecond <= 0) throw new Error("Gemini video pricing is not configured.");
  const usdInr = numEnv("USD_INR_RATE", DEFAULT_USD_INR);
  const providerCostInr = usdPerSecond * duration * usdInr;
  const finalInr = Math.ceil((providerCostInr + duration * 2) * 100) / 100;
  return { finalInr, amountPaise: Math.ceil(finalInr * 100) };
}

async function getFalQuote(model: any, duration: number, resolution: string, audio: boolean, aspectRatio: string) {
  const falKey = Deno.env.get("FAL_KEY");
  if (!falKey) throw new Error("FAL_KEY is not configured in Supabase Secrets.");
  let providerCostUsd = 0;
  let livePriceUsed = false;
  const pricingUrl = new URL("https://api.fal.ai/v1/models/pricing");
  pricingUrl.searchParams.set("endpoint_id", String(model.model_id));
  const response = await fetch(pricingUrl, { headers: { "Authorization": `Key ${falKey}`, "Accept": "application/json" } });
  if (response.ok) {
    const payload = await response.json().catch(() => ({}));
    const prices = Array.isArray(payload?.prices) ? payload.prices : [];
    const endpointPrices = prices.filter((p: any) => !p?.endpoint_id || p.endpoint_id === model.model_id);
    if (endpointPrices.length) {
      const resolutionPrices = endpointPrices.filter((p: any) => {
        const label = [p?.resolution, p?.label, p?.name, p?.description, p?.unit_label, p?.variant].filter(Boolean).join(" ").toLowerCase();
        const hasResolution = /(?:360p|480p|720p|768p|1080p|2k|4k)/.test(label);
        return !hasResolution || label.includes(resolution.toLowerCase());
      });
      const audioPrices = resolutionPrices.filter((p: any) => {
        const explicit = p?.audio ?? p?.generate_audio ?? p?.with_audio;
        if (typeof explicit === "boolean") return explicit === audio;
        const label = [p?.label, p?.name, p?.description, p?.unit_label, p?.variant].filter(Boolean).join(" ").toLowerCase();
        if (/without audio|no audio|audio off|audio disabled/.test(label)) return !audio;
        if (/with audio|audio on|audio enabled/.test(label)) return audio;
        return true;
      });
      const candidates = audioPrices.length ? audioPrices : resolutionPrices.length ? resolutionPrices : endpointPrices;
      const price = candidates.reduce((best: any, current: any) =>
        !best || Number(current?.unit_price) > Number(best?.unit_price) ? current : best, null);
      const unitPrice = Number(price?.unit_price);
      const unit = String(price?.unit ?? "").toLowerCase();
      if (Number.isFinite(unitPrice) && unitPrice > 0) {
        if (unit.includes("second")) {
          providerCostUsd = unitPrice * duration;
          livePriceUsed = true;
        } else if (unit.includes("1000") && unit.includes("token")) {
          const dimensions: Record<string, [number, number]> = {
            "360p": [640, 360], "480p": [854, 480], "720p": [1280, 720],
            "768p": [1366, 768], "1080p": [1920, 1080], "2k": [2560, 1440], "4k": [3840, 2160],
          };
          const [width, height] = dimensions[resolution.toLowerCase()] ?? dimensions["720p"];
          const tokens = Math.ceil((width * height * 24 * duration) / 1024);
          providerCostUsd = (tokens / 1000) * unitPrice;
          livePriceUsed = true;
        } else if (/^(video|request|generation|output)$/.test(unit)) {
          providerCostUsd = unitPrice;
          livePriceUsed = true;
        }
      }
    }
  }
  if (!livePriceUsed) {
    const fallbackRate = Number(model.starting_api_price_usd_per_second);
    if (!Number.isFinite(fallbackRate) || fallbackRate <= 0) {
      throw new Error("fal.ai did not return a usable live price for this model. This model is temporarily unavailable for paid generation.");
    }
    providerCostUsd = fallbackRate * duration;
  }
  const usdInr = numEnv("USD_INR_RATE", DEFAULT_USD_INR);
  const providerCostInr = providerCostUsd * usdInr;
  const finalInr = Math.ceil((providerCostInr + duration * 2) * 100) / 100;
  return { finalInr, amountPaise: Math.ceil(finalInr * 100), livePriceUsed };
}

let lastFalCatalogSyncAt = 0;

function resolveFalSchema(schema: any, spec: any, depth = 0): any {
  if (!schema || depth > 8) return schema ?? {};
  if (typeof schema.$ref === "string") {
    const name = schema.$ref.split("/").pop();
    return resolveFalSchema(spec?.components?.schemas?.[name] ?? spec?.definitions?.[name], spec, depth + 1);
  }
  if (Array.isArray(schema.allOf)) {
    return schema.allOf.reduce((merged: any, part: any) => {
      const resolved = resolveFalSchema(part, spec, depth + 1);
      return { ...merged, ...resolved, properties: { ...(merged.properties ?? {}), ...(resolved?.properties ?? {}) }, required: [...new Set([...(merged.required ?? []), ...(resolved?.required ?? [])])] };
    }, { ...schema });
  }
  return schema;
}

function enumValues(property: any): any[] {
  if (Array.isArray(property?.enum)) return property.enum;
  for (const key of ["anyOf", "oneOf"]) {
    if (Array.isArray(property?.[key])) {
      const values = property[key].flatMap((item: any) => Array.isArray(item?.enum) ? item.enum : []);
      if (values.length) return values;
    }
  }
  return [];
}

function falDurationNumber(value: unknown): number | null {
  if (typeof value === "number" && Number.isFinite(value)) return Math.round(value);
  if (typeof value !== "string") return null;
  const match = value.match(/[0-9]+/);
  if (!match) return null;
  const number = Number(match[0]);
  return Number.isFinite(number) && number >= 1 && number <= 60 ? Math.round(number) : null;
}

async function syncFalCatalog(admin: ReturnType<typeof createClient>) {
  if (Date.now() - lastFalCatalogSyncAt < 10 * 60 * 1000) return;
  const pages: any[] = [];
  let cursor: string | null = null;
  for (let page = 0; page < 5; page++) {
    const url = new URL("https://api.fal.ai/v1/models");
    url.searchParams.set("category", "text-to-video");
    url.searchParams.set("status", "active");
    url.searchParams.set("limit", "100");
    url.searchParams.set("expand", "openapi-3.0");
    if (cursor) url.searchParams.set("cursor", cursor);
    const key = Deno.env.get("FAL_KEY");
    const response = await fetch(url, {
      headers: { "Accept": "application/json", ...(key ? { "Authorization": `Key ${key}` } : {}) },
      signal: AbortSignal.timeout(20000),
    });
    if (!response.ok) throw new Error(`fal model catalog returned HTTP ${response.status}`);
    const payload = await response.json().catch(() => ({}));
    pages.push(...(Array.isArray(payload?.models) ? payload.models : []));
    cursor = typeof payload?.next_cursor === "string" ? payload.next_cursor : null;
    if (!cursor) break;
  }

  const rows: any[] = [];
  for (const item of pages) {
    const endpointId = String(item?.endpoint_id ?? "");
    const metadata = item?.metadata ?? {};
    if (!endpointId || metadata?.category !== "text-to-video" || metadata?.status !== "active") continue;
    if (metadata?.license_type !== "commercial") continue;
    const spec = item?.openapi;
    if (!spec || spec?.error) continue;
    const operations = Object.values(spec?.paths ?? {}) as any[];
    const post = operations.map((path: any) => path?.post).find(Boolean);
    const rawSchema = post?.requestBody?.content?.["application/json"]?.schema;
    const inputSchema = resolveFalSchema(rawSchema, spec);
    const properties = inputSchema?.properties ?? {};
    const required = Array.isArray(inputSchema?.required) ? inputSchema.required : [];
    const promptField = ["prompt", "text_prompt", "description"].find((key) => properties[key]);
    const durationField = ["duration", "duration_seconds", "video_duration", "seconds"].find((key) => properties[key]);
    if (!promptField || !durationField) continue;
    const durationProperty = properties[durationField];
    const rawDurations = enumValues(durationProperty);
    let durations = rawDurations.map(falDurationNumber).filter((value: number | null): value is number => value !== null);
    if (!durations.length && Number.isFinite(Number(durationProperty?.minimum)) && Number.isFinite(Number(durationProperty?.maximum))) {
      const minimum = Math.max(1, Math.ceil(Number(durationProperty.minimum)));
      const maximum = Math.min(60, Math.floor(Number(durationProperty.maximum)));
      const step = Math.max(1, Number(durationProperty?.multipleOf ?? 1));
      for (let value = minimum; value <= maximum; value += step) durations.push(value);
    }
    durations = [...new Set(durations)].sort((a: number, b: number) => a - b);
    if (!durations.length) continue;

    const resolutionField = ["resolution", "video_resolution", "quality"].find((key) => properties[key] && enumValues(properties[key]).length);
    const aspectField = ["aspect_ratio", "aspectRatio"].find((key) => properties[key]);
    const audioField = ["generate_audio", "audio", "with_audio"].find((key) => properties[key] && properties[key].type === "boolean");
    const resolutions = resolutionField ? enumValues(properties[resolutionField]).map(String) : [];
    const aspectRatios = aspectField && enumValues(properties[aspectField]).length
      ? enumValues(properties[aspectField]).map(String)
      : ["16:9", "9:16"];
    const requiredDefaults: Record<string, unknown> = {};
    let unsupportedRequired = false;
    for (const field of required) {
      if ([promptField, durationField, resolutionField, aspectField, audioField].includes(field)) continue;
      const property = properties[field];
      if (property && Object.prototype.hasOwnProperty.call(property, "default")) requiredDefaults[field] = property.default;
      else if (property && enumValues(property).length) requiredDefaults[field] = enumValues(property)[0];
      else unsupportedRequired = true;
    }
    if (unsupportedRequired) continue;

    const description = String(metadata?.description ?? "fal.ai text-to-video generation endpoint.");
    const hasNativeAudio = /native audio|synchronized audio|audio and video together/i.test(description);
    rows.push({
      provider: "fal.ai",
      model_id: endpointId,
      display_name: String(metadata?.display_name ?? endpointId),
      description: description.slice(0, 1200),
      supported_durations: durations,
      supported_resolutions: resolutions,
      supported_aspect_ratios: aspectRatios,
      supports_audio: Boolean(audioField || hasNativeAudio),
      audio_pricing_note: audioField ? "Audio can be toggled; final quote uses fal's current endpoint price." : hasNativeAudio ? "Native synchronized audio is included by this model." : "This endpoint does not expose an audio option.",
      pricing_note: "Live fal pricing API is queried when the customer selects this model.",
      source_url: `https://fal.ai/models/${endpointId}`,
      is_customer_enabled: LOW_COST_FAL_VIDEO_ALLOWLIST.has(endpointId),
      generation_modes: ["text_to_video"],
      commercial_use_note: "fal catalog currently marks this endpoint for commercial use.",
      fal_audio_mode: audioField ? "optional" : hasNativeAudio ? "native" : "none",
      fal_input_schema: {
        promptField,
        durationField,
        durationType: durationProperty?.type ?? "string",
        durationEnum: rawDurations,
        resolutionField: resolutionField ?? null,
        aspectRatioField: aspectField ?? null,
        audioField: audioField ?? null,
        requiredDefaults,
      },
    });
  }
  if (rows.length) {
    const { error } = await admin.from("ai_video_model_catalog").upsert(rows, { onConflict: "provider,model_id" });
    if (error) throw new Error("Could not save fal.ai model catalog: " + error.message);
  }
  lastFalCatalogSyncAt = Date.now();
}

function buildFalInput(model: any, prompt: string, duration: number, resolution: string, aspectRatio: string, audio: boolean): Record<string, unknown> {
  const schema = model?.fal_input_schema;
  if (schema && typeof schema === "object" && schema.promptField && schema.durationField) {
    const input: Record<string, unknown> = { ...(schema.requiredDefaults ?? {}) };
    input[schema.promptField] = prompt;
    const rawDuration = Array.isArray(schema.durationEnum)
      ? schema.durationEnum.find((value: unknown) => falDurationNumber(value) === duration)
      : undefined;
    if (rawDuration !== undefined) input[schema.durationField] = rawDuration;
    else input[schema.durationField] = schema.durationType === "string" ? String(duration) : duration;
    if (schema.resolutionField && Array.isArray(model.supported_resolutions) && model.supported_resolutions.includes(resolution)) input[schema.resolutionField] = resolution;
    if (schema.aspectRatioField && Array.isArray(model.supported_aspect_ratios) && model.supported_aspect_ratios.includes(aspectRatio)) input[schema.aspectRatioField] = aspectRatio;
    if (schema.audioField) input[schema.audioField] = audio;
    return input;
  }
  const input: Record<string, unknown> = { prompt };
  const modelId = String(model?.model_id ?? "").toLowerCase();
  if (modelId.includes("kling-video/v2.5")) {
    Object.assign(input, { duration: String(duration), aspect_ratio: aspectRatio, enable_safety_checker: true, negative_prompt: "blur, distort, flicker, low quality, watermark, unreadable text", cfg_scale: 0.5 });
  } else {
    input.duration = duration;
    input.aspect_ratio = aspectRatio;
    if (Array.isArray(model.supported_resolutions) && model.supported_resolutions.includes(resolution)) input.resolution = resolution;
    if (model.fal_audio_mode === "optional") input.generate_audio = audio;
    if (modelId.includes("veo3.1")) input.duration = `${duration}s`;
    if (modelId.includes("kling-video/v3")) input.duration = String(duration);
    if (modelId.includes("seedance")) input.generate_audio = true;
    if (modelId.includes("minimax/h3")) input.duration = String(duration);
  }
  return input;
}

function referenceCapabilities(row: any) {
  const id = String(row?.model_id ?? "");
  if (row?.provider === "magic_hour") {
    const both = new Set(["kling-3.0", "minimax-h3", "seedance-2.0-mini", "wan-3.0"]);
    return { supportsImageReference: true, supportsVideoReference: both.has(id) };
  }
  if (row?.provider === "fal.ai") {
    if (id.includes("minimax/h3-max-turbo")) return { supportsImageReference: true, supportsVideoReference: true };
    if (id.includes("xai/grok-imagine-video") || id.includes("heygen/heygen-video")) return { supportsImageReference: true, supportsVideoReference: false };
  }
  return { supportsImageReference: false, supportsVideoReference: false };
}
function falEndpointForReferences(modelId: string, hasImage: boolean, hasVideo: boolean): string {
  if (modelId.includes("minimax/h3-max-turbo") && (hasImage || hasVideo)) return "minimax/h3-max-turbo/reference-to-video";
  if (modelId.includes("xai/grok-imagine-video") && hasImage) return "xai/grok-imagine-video/image-to-video";
  if (modelId.includes("heygen/heygen-video") && hasImage) return "heygen/heygen-video/image-to-video";
  return modelId;
}
async function uploadMagicHourReference(base64: string, mimeType: string, kind: "image" | "video"): Promise<string> {
  const mime = mimeType.split(";")[0].toLowerCase();
  const extensions: Record<string,string> = {
    "image/jpeg":"jpg","image/png":"png","image/webp":"webp","image/heic":"heic",
    "video/mp4":"mp4","video/quicktime":"mov","video/webm":"webm","video/x-m4v":"m4v",
  };
  const extension = extensions[mime];
  if (!extension) throw new Error("This reference file type is not supported.");
  const binary = atob(base64);
  const limit = (kind === "image" ? 12 : 20) * 1024 * 1024;
  if (!binary.length || binary.length > limit) throw new Error("Reference file is empty or too large.");
  const bytes = new Uint8Array(binary.length);
  for (let i=0;i<binary.length;i++) bytes[i]=binary.charCodeAt(i);
  const response = await mhFetch("/v1/files/upload-urls", "POST", { items: [{ type: kind, extension }] });
  const item = response?.items?.[0] ?? response?.data?.items?.[0];
  const uploadUrl = item?.upload_url ?? item?.uploadUrl;
  const filePath = item?.file_path ?? item?.filePath;
  if (typeof uploadUrl !== "string" || typeof filePath !== "string") throw new Error("Magic Hour did not return a valid reference upload URL.");
  const put = await fetch(uploadUrl, { method:"PUT", headers:{"Content-Type":mime}, body:bytes });
  if (!put.ok) throw new Error("Magic Hour reference upload failed (HTTP " + put.status + ").");
  return filePath;
}

function toCustomerModel(row: any) {
  return {
    provider: row.provider,
    modelId: row.model_id,
    name: row.display_name,
    description: row.description,
    supportedDurations: row.supported_durations,
    supportedResolutions: row.supported_resolutions,
    aspectRatios: row.supported_aspect_ratios,
    supportsAudio: row.supports_audio,
    audioNote: row.audio_pricing_note,
    generationModes: row.generation_modes ?? ["text_to_video"],
    enabled: row.is_customer_enabled,
    falAudioMode: row.fal_audio_mode ?? null,
    ...referenceCapabilities(row),
  };
}

async function handleStatus(body: Record<string, unknown>, userId: string, admin: ReturnType<typeof createClient>): Promise<Response> {
    const requestId = typeof body.requestId === "string" ? body.requestId : "";
    if (requestId.startsWith("gm_")) {
      const geminiKey = Deno.env.get("GEMINI_API_KEY");
      if (!geminiKey) return json({ error: "GEMINI_API_KEY is not configured in Supabase Secrets." }, 503);
      const { data: geminiJob, error: geminiJobError } = await admin.from("ai_video_jobs")
        .select("request_id,user_id,status,model_id,storage_path")
        .eq("request_id", requestId).eq("user_id", userId).eq("provider", "gemini").maybeSingle();
      if (geminiJobError || !geminiJob) return json({ error: "Video request not found." }, 404);
      try {
        const operationId = requestId.slice(3).split("/").pop() ?? "";
        const operationResponse = await fetch(`https://generativelanguage.googleapis.com/v1beta/interactions/${encodeURIComponent(operationId)}`, {
          headers: { "x-goog-api-key": geminiKey, "Api-Revision": "2026-05-20" },
        });
        const operation = await operationResponse.json().catch(() => ({}));
        if (!operationResponse.ok) throw new Error(typeof operation?.error?.message === "string" ? operation.error.message : `Gemini video status failed (HTTP ${operationResponse.status}).`);
        const state = String(operation?.status ?? "in_progress").toLowerCase();
        if (state === "failed" || state === "cancelled" || state === "canceled") {
          const { error: refundError } = await admin.rpc("refund_ai_video_job", { p_request_id: requestId, p_user_id: userId });
          if (refundError) throw new Error("Video failed, but wallet refund could not be completed. Contact support.");
          return json({ status: "FAILED", error: "वीडियो नहीं बन पाया। आपके वॉलेट में पैसे वापस कर दिए गए हैं।" });
        }
        if (state !== "completed" && operation?.done !== true) {
          await admin.from("ai_video_jobs").update({ status: "IN_PROGRESS" }).eq("request_id", requestId).eq("user_id", userId);
          return json({ status: "IN_PROGRESS" });
        }

        let signedUrl: string | null = null;
        if (geminiJob.storage_path) {
          const { data: signed, error: signedError } = await admin.storage.from("ai-generated-videos").createSignedUrl(geminiJob.storage_path, 3600);
          if (signedError) throw new Error("The generated video link could not be refreshed.");
          signedUrl = signed?.signedUrl ?? null;
        } else {
          const steps = Array.isArray(operation?.steps) ? operation.steps : [];
          let videoPart: any = null;
          for (const step of steps) {
            if (step?.type !== "model_output" || !Array.isArray(step?.content)) continue;
            videoPart = step.content.find((part: any) => part?.type === "video");
            if (videoPart) break;
          }
          if (!videoPart) throw new Error("Gemini completed but did not return a video file.");
          let bytes: Uint8Array;
          if (typeof videoPart.data === "string" && videoPart.data.length > 0) {
            const binary = atob(videoPart.data);
            bytes = new Uint8Array(binary.length);
            for (let i = 0; i < binary.length; i++) bytes[i] = binary.charCodeAt(i);
          } else if (typeof videoPart.uri === "string" && videoPart.uri.startsWith("https://")) {
            const download = await fetch(videoPart.uri, { headers: { "x-goog-api-key": geminiKey } });
            if (!download.ok) throw new Error("Gemini video file could not be downloaded.");
            bytes = new Uint8Array(await download.arrayBuffer());
          } else {
            throw new Error("Gemini returned an unsupported video file format.");
          }
          if (bytes.length === 0 || bytes.length > 100 * 1024 * 1024) throw new Error("Gemini video file is empty or exceeds 100 MB.");
          const storagePath = `${userId}/${operationId}.mp4`;
          const { error: uploadError } = await admin.storage.from("ai-generated-videos").upload(storagePath, bytes, {
            contentType: "video/mp4",
            upsert: true,
          });
          if (uploadError) throw new Error("The generated video could not be saved securely.");
          const { data: signed, error: signedError } = await admin.storage.from("ai-generated-videos").createSignedUrl(storagePath, 3600);
          if (signedError) throw new Error("The generated video link could not be created.");
          signedUrl = signed?.signedUrl ?? null;
          await admin.from("ai_video_jobs").update({ status: "COMPLETED", storage_path: storagePath }).eq("request_id", requestId).eq("user_id", userId);
        }
        if (!signedUrl) throw new Error("The generated video link is unavailable.");
        await admin.from("ai_video_jobs").update({ status: "COMPLETED" }).eq("request_id", requestId).eq("user_id", userId);
        return json({ status: "COMPLETED", videoUrl: signedUrl, expiresInSeconds: 3600 });
      } catch (error) {
        const message = error instanceof Error ? error.message : "Could not check Gemini video status.";
        return json({ error: message }, Number((error as any)?.status) || 502);
      }
    }
    if (requestId.startsWith("fal_")) {
      const falKey = Deno.env.get("FAL_KEY");
      if (!falKey) return json({ error: "FAL_KEY is not configured in Supabase Secrets." }, 503);
      const { data: falJob, error: falJobError } = await admin.from("ai_video_jobs")
        .select("request_id,user_id,status,model_id")
        .eq("request_id", requestId).eq("user_id", userId).eq("provider", "fal.ai").maybeSingle();
      if (falJobError || !falJob) return json({ error: "Video request not found." }, 404);
      const rawId = requestId.slice(4);
      const modelPath = String(falJob.model_id ?? "");
      try {
        const statusResponse = await fetch(`https://queue.fal.run/${modelPath}/requests/${encodeURIComponent(rawId)}/status`, {
          headers: { "Authorization": `Key ${falKey}` },
        });
        const statusData = await statusResponse.json().catch(() => ({}));
        if (!statusResponse.ok) throw new Error(`fal.ai status check failed (HTTP ${statusResponse.status}).`);
        const falStatus = String(statusData?.status ?? "IN_PROGRESS");
        if (falStatus === "COMPLETED") {
          const resultResponse = await fetch(`https://queue.fal.run/${modelPath}/requests/${encodeURIComponent(rawId)}`, {
            headers: { "Authorization": `Key ${falKey}` },
          });
          const result = await resultResponse.json().catch(() => ({}));
          if (!resultResponse.ok || typeof result?.video?.url !== "string") throw new Error("fal.ai video result is not available yet.");
          await admin.from("ai_video_jobs").update({ status: "COMPLETED" }).eq("request_id", requestId).eq("user_id", userId);
          return json({ status: "COMPLETED", videoUrl: result.video.url, contentType: result.video.content_type ?? "video/mp4" });
        }
        if (falStatus === "FAILED" || falStatus === "CANCELLED") {
          const { error: refundError } = await admin.rpc("refund_ai_video_job", { p_request_id: requestId, p_user_id: userId });
          if (refundError) throw new Error("Video failed, but wallet refund could not be completed. Contact support.");
          return json({ status: "FAILED", error: "वीडियो नहीं बन पाया। आपके वॉलेट में पैसे वापस कर दिए गए हैं।" });
        }
        const normalized = falStatus === "IN_QUEUE" ? "IN_QUEUE" : "IN_PROGRESS";
        await admin.from("ai_video_jobs").update({ status: normalized }).eq("request_id", requestId).eq("user_id", userId);
        return json({ status: normalized });
      } catch (error) {
        const message = error instanceof Error ? error.message : "Could not check fal.ai video status.";
        return json({ error: message }, Number((error as any)?.status) || 502);
      }
    }
    if (!requestId.startsWith("mh_") || requestId.length < 8) return json({ error: "Invalid video request reference." }, 400);
    const { data: job, error: jobError } = await admin.from("ai_video_jobs")
      .select("request_id,user_id,status,refunded_at,wallet_charge_id,model_id")
      .eq("request_id", requestId)
      .eq("user_id", userId)
      .eq("provider", "magic_hour")
      .maybeSingle();
    if (jobError || !job) return json({ error: "Video request not found." }, 404);
    try {
      const projectId = requestId.slice(3);
      const result = await mhFetch(`/v1/video-projects/${encodeURIComponent(projectId)}`);
      const status = String(result?.status ?? "queued");
      if (status === "complete") {
        await admin.from("ai_video_jobs").update({
          status: "COMPLETED",
          provider_credits_actual: Number.isFinite(Number(result?.credits_charged)) ? Number(result.credits_charged) : null,
        }).eq("request_id", requestId).eq("user_id", userId);
        return json({ status: "COMPLETED", videoUrl: result?.downloads?.[0]?.url ?? null, expiresAt: result?.downloads?.[0]?.expires_at ?? null });
      }
      if (status === "error" || status === "canceled") {
        const { error: refundError } = await admin.rpc("refund_ai_video_job", {
          p_request_id: requestId,
          p_user_id: userId,
        });
        if (refundError) throw new Error("Video failed, but wallet refund could not be completed. Contact support.");
        return json({ status: "FAILED", error: "वीडियो नहीं बन पाया। आपके वॉलेट में पैसे वापस कर दिए गए हैं।" });
      }
      const normalized = status === "queued" ? "IN_QUEUE" : "IN_PROGRESS";
      await admin.from("ai_video_jobs").update({ status: normalized })
        .eq("request_id", requestId).eq("user_id", userId);
      return json({ status: normalized });
    } catch (error) {
      const message = error instanceof Error ? error.message : "Could not check video status.";
      return json({ error: message }, Number((error as any)?.status) || 502);
    }
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY");
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!supabaseUrl || !anonKey || !serviceKey) return json({ error: "Supabase function environment is incomplete." }, 503);

  const authHeader = req.headers.get("Authorization");
  if (!authHeader) return json({ error: "Sign in is required." }, 401);
  const userClient = createClient(supabaseUrl, anonKey, {
    global: { headers: { Authorization: authHeader } },
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const { data: authData, error: authError } = await userClient.auth.getUser();
  if (authError || !authData.user) return json({ error: "Your session is invalid. Please sign in again." }, 401);

  let body: Record<string, unknown>;
  try { body = await req.json(); } catch { return json({ error: "Invalid JSON request." }, 400); }
  const action = typeof body.action === "string" ? body.action : "models";
  const admin = createClient(supabaseUrl, serviceKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  if (action === "status") return await handleStatus(body, authData.user.id, admin);

  if (action === "health") {
    const configured = Boolean(Deno.env.get("MAGIC_HOUR_API_KEY"));
    if (!configured) return json({ ok: false, authenticated: true, magicHourApiKeyConfigured: false, magicHourApiConnected: false, error: "MAGIC_HOUR_API_KEY is missing from Supabase Secrets." }, 503);
    try {
      await mhFetch("/v1/account");
      return json({
        ok: true,
        authenticated: true,
        magicHourApiKeyConfigured: true,
        magicHourApiConnected: true,
        commercialGenerationEnabled: Deno.env.get("MAGIC_HOUR_COMMERCIAL_READY") === "true",
        pricingConfigured: true,
      });
    } catch (error) {
      const message = error instanceof Error ? error.message : "Magic Hour API connection failed.";
      return json({ ok: false, authenticated: true, magicHourApiKeyConfigured: true, magicHourApiConnected: false, error: message }, Number((error as any)?.status) || 502);
    }
  }

  if (action === "models") {
    try { await syncFalCatalog(admin); } catch (_) { /* Keep the last known catalog available when fal discovery is temporarily unavailable. */ }
    const { data, error } = await admin.from("ai_video_model_catalog")
      .select("provider,model_id,display_name,description,supported_durations,supported_resolutions,supported_aspect_ratios,supports_audio,audio_pricing_note,is_customer_enabled,generation_modes,fal_audio_mode")
      .eq("is_customer_enabled", true)
      .order("provider", { ascending: true })
      .order("display_name", { ascending: true });
    if (error) return json({ error: "Video model catalog is temporarily unavailable." }, 503);
    return json({ ok: true, models: (data ?? []).map(toCustomerModel), count: data?.length ?? 0 });
  }

  const modelId = typeof body.modelId === "string" ? body.modelId : "";
  const provider = typeof body.provider === "string" ? body.provider : "magic_hour";
  const duration = Number(body.durationSeconds);
  const resolution = typeof body.resolution === "string" ? body.resolution : "720p";
  const audio = body.audio === true;
  if (!modelId || !validDuration(duration)) return json({ error: "Choose a valid model and video duration." }, 400);
  if (!["magic_hour", "fal.ai", "gemini"].includes(provider)) return json({ error: "Unsupported video provider." }, 400);

  const { data: model, error: modelError } = await admin.from("ai_video_model_catalog")
    .select("provider,model_id,display_name,supported_durations,supported_resolutions,supported_aspect_ratios,supports_audio,is_customer_enabled,starting_api_price_usd_per_second,fal_audio_mode,fal_input_schema")
    .eq("provider", provider)
    .eq("model_id", modelId)
    .maybeSingle();
  if (modelError || !model || !model.is_customer_enabled) return json({ error: "This video model is not currently available." }, 404);
  if (!Array.isArray(model.supported_durations) || !model.supported_durations.includes(duration)) {
    return json({ error: "This duration is not supported by the selected model.", supportedDurations: model.supported_durations ?? [] }, 400);
  }
  if (Array.isArray(model.supported_resolutions) && model.supported_resolutions.length > 0 && !model.supported_resolutions.includes(resolution)) {
    return json({ error: "This resolution is not supported by the selected model.", supportedResolutions: model.supported_resolutions }, 400);
  }
  if (audio && model.supports_audio !== true) return json({ error: "Audio is not supported by this model." }, 400);

  if (action === "quote") {
    try {
      const hasImage = body.hasImageReference === true || (typeof body.referenceImageBase64 === "string" && body.referenceImageBase64.length > 0);
      const hasVideo = body.hasVideoReference === true || (typeof body.referenceVideoBase64 === "string" && body.referenceVideoBase64.length > 0);
      const falEndpoint = provider === "fal.ai" ? falEndpointForReferences(modelId, hasImage, hasVideo) : modelId;
      const q = provider === "magic_hour"
        ? await getQuote(modelId, duration, resolution, audio, hasImage && !hasVideo ? "image-to-video" : "text-to-video")
        : provider === "fal.ai"
          ? await getFalQuote({ ...model, model_id: falEndpoint }, duration, resolution, audio, typeof body.aspectRatio === "string" ? body.aspectRatio : "9:16")
          : getGeminiQuote(model, duration);
      return json({
        ok: true, provider, modelId, durationSeconds: duration,
        resolution: model.supported_resolutions?.length ? resolution : null,
        audio, customerPriceInr: q.finalInr,
        customerPriceDisplay: `₹${q.finalInr.toFixed(2)}`,
      });
    } catch (error) {
      const message = error instanceof Error ? error.message : "Could not estimate video price.";
      return json({ error: message }, Number((error as any)?.status) || 502);
    }
  }

  if (action === "generate") {
    if (provider === "magic_hour" && Deno.env.get("MAGIC_HOUR_COMMERCIAL_READY") !== "true") {
      return json({
        error: "Magic Hour public/commercial generation is not enabled yet. Confirm a paid plan or credit pack with commercial-use rights, then set MAGIC_HOUR_COMMERCIAL_READY=true in Supabase Secrets.",
      }, 403);
    }
    const prompt = typeof body.prompt === "string" ? body.prompt.trim() : "";
    const referenceImageBase64 = typeof body.referenceImageBase64 === "string" ? body.referenceImageBase64 : "";
    const referenceVideoBase64 = typeof body.referenceVideoBase64 === "string" ? body.referenceVideoBase64 : "";
    const referenceImageMime = typeof body.referenceImageMimeType === "string" ? body.referenceImageMimeType : "image/jpeg";
    const referenceVideoMime = typeof body.referenceVideoMimeType === "string" ? body.referenceVideoMimeType : "video/mp4";
    const capabilities = referenceCapabilities(model);
    if (referenceImageBase64 && !capabilities.supportsImageReference) return json({ error: "This model does not support image references." }, 400);
    if (referenceVideoBase64 && !capabilities.supportsVideoReference) return json({ error: "This model does not support video references." }, 400);
    if (referenceImageBase64.length > 17 * 1024 * 1024) return json({ error: "Reference image is too large. Choose an image under 12 MB." }, 413);
    if (referenceVideoBase64.length > 28 * 1024 * 1024) return json({ error: "Reference video is too large. Choose a video under 20 MB." }, 413);
    if (!prompt || prompt.length > 20000) return json({ error: "Enter a video prompt (maximum 20,000 characters)." }, 400);
    const aspectRatio = typeof body.aspectRatio === "string" ? body.aspectRatio : "9:16";
    if (!["9:16", "16:9", "1:1"].includes(aspectRatio) || (Array.isArray(model.supported_aspect_ratios) && !model.supported_aspect_ratios.includes(aspectRatio))) {
      return json({ error: "This aspect ratio is not supported by the selected model." }, 400);
    }

    const hasImageReference = referenceImageBase64.length > 0;
    const hasVideoReference = referenceVideoBase64.length > 0;
    const falEndpointId = provider === "fal.ai" ? falEndpointForReferences(modelId, hasImageReference, hasVideoReference) : modelId;
    let quote: { finalInr: number; amountPaise: number; credits?: number };
    try {
      quote = provider === "magic_hour"
        ? await getQuote(modelId, duration, resolution, audio, hasImageReference && !hasVideoReference ? "image-to-video" : "text-to-video")
        : provider === "fal.ai"
          ? await getFalQuote({ ...model, model_id: falEndpointId }, duration, resolution, audio, typeof body.aspectRatio === 'string' ? body.aspectRatio : '9:16')
          : getGeminiQuote(model, duration);
    } catch (error) {
      const message = error instanceof Error ? error.message : "Could not estimate video price.";
      return json({ error: message }, Number((error as any)?.status) || 502);
    }

    if (provider === "gemini") {
      const geminiKey = Deno.env.get("GEMINI_API_KEY");
      if (!geminiKey) return json({ error: "GEMINI_API_KEY is not configured in Supabase Secrets." }, 503);
      const { data: charge, error: chargeError } = await admin.rpc("consume_bharat_saathi_wallet_custom_video", {
        p_user_id: authData.user.id,
        p_duration_seconds: duration,
        p_amount_paise: quote.amountPaise,
        p_model_id: modelId,
      });
      if (chargeError) return json({ error: "Wallet service is temporarily unavailable. No video was started." }, 503);
      if (!charge?.allowed) return json({
        error: "आपके वॉलेट में इस वीडियो के लिए पर्याप्त बैलेंस नहीं है।",
        requiredAmountInr: (quote.amountPaise / 100).toFixed(2),
        walletBalanceInr: (Number(charge?.walletBalancePaise ?? 0) / 100).toFixed(2),
      }, 402);
      try {
        const submit = await fetch("https://generativelanguage.googleapis.com/v1beta/interactions", {
          method: "POST",
          headers: { "x-goog-api-key": geminiKey, "Api-Revision": "2026-05-20", "Content-Type": "application/json" },
          body: JSON.stringify({
            model: modelId,
            input: [{ type: "text", text: prompt }],
            response_format: {
              type: "video",
              duration: `${duration}s`,
              resolution,
              aspect_ratio: aspectRatio,
            },
            background: true,
            store: true,
          }),
        });
        const interaction = await submit.json().catch(() => ({}));
        if (!submit.ok) throw new Error(typeof interaction?.error?.message === "string" ? interaction.error.message : `Gemini video request failed (HTTP ${submit.status}).`);
        const rawId = typeof interaction?.id === "string" ? interaction.id : typeof interaction?.name === "string" ? interaction.name : "";
        const operationId = rawId.split("/").pop() ?? "";
        if (!operationId) throw new Error("Gemini did not return an interaction ID.");
        const requestId = `gm_${operationId}`;
        const { error: jobError } = await admin.from("ai_video_jobs").insert({
          request_id: requestId,
          user_id: authData.user.id,
          credit_source: "wallet",
          status: "IN_QUEUE",
          wallet_charge_id: charge.chargeId,
          duration_seconds: duration,
          provider: "gemini",
          model_id: modelId,
          customer_price_paise: quote.amountPaise,
        });
        if (jobError) {
          await admin.rpc("refund_bharat_saathi_wallet_credit", { p_charge_id: charge.chargeId });
          return json({ error: "Gemini interaction could not be saved. Wallet refund requested.", refund: true }, 500);
        }
        return json({
          ok: true, requestId, provider: "gemini", modelId, status: "IN_QUEUE",
          durationSeconds: duration, customerPriceInr: quote.finalInr,
          walletBalanceInr: (Number(charge.walletBalancePaise ?? 0) / 100).toFixed(2),
        }, 202);
      } catch (error) {
        await admin.rpc("refund_bharat_saathi_wallet_credit", { p_charge_id: charge.chargeId });
        const message = error instanceof Error ? error.message : "Gemini could not start the video.";
        return json({ error: `Video could not be started: ${message}. Wallet refund has been requested.`, refund: true }, Number((error as any)?.status) || 502);
      }
    }

    if (provider === "fal.ai") {
      const falKey = Deno.env.get("FAL_KEY");
      if (!falKey) return json({ error: "FAL_KEY is not configured in Supabase Secrets." }, 503);
      const { data: charge, error: chargeError } = await admin.rpc("consume_bharat_saathi_wallet_custom_video", {
        p_user_id: authData.user.id,
        p_duration_seconds: duration,
        p_amount_paise: quote.amountPaise,
        p_model_id: modelId,
      });
      if (chargeError) return json({ error: "Wallet service is temporarily unavailable. No video was started." }, 503);
      if (!charge?.allowed) return json({
        error: "आपके वॉलेट में इस वीडियो के लिए पर्याप्त बैलेंस नहीं है।",
        requiredAmountInr: (quote.amountPaise / 100).toFixed(2),
        walletBalanceInr: (Number(charge?.walletBalancePaise ?? 0) / 100).toFixed(2),
      }, 402);
      try {
        const imageUri = hasImageReference ? `data:${referenceImageMime};base64,${referenceImageBase64}` : "";
        const videoUri = hasVideoReference ? `data:${referenceVideoMime};base64,${referenceVideoBase64}` : "";
        let input: Record<string, unknown>;
        if (modelId.includes("minimax/h3-max-turbo") && (hasImageReference || hasVideoReference)) {
          input = {
            prompt: prompt + (hasImageReference ? " Use Image 1 as the visual subject reference." : "") + (hasVideoReference ? " Use Video 1 as the movement reference." : ""),
            duration, resolution: resolution.toUpperCase(), aspect_ratio: aspectRatio,
            prompt_expansion_mode: "disabled",
            ...(hasImageReference ? { reference_image_urls: [imageUri] } : {}),
            ...(hasVideoReference ? { reference_video_urls: [videoUri] } : {}),
          };
        } else if (hasImageReference && modelId.includes("xai/grok-imagine-video")) {
          input = { prompt, duration, resolution: resolution.toLowerCase(), image_url: imageUri };
        } else if (hasImageReference && modelId.includes("heygen/heygen-video")) {
          input = { prompt, duration, resolution: resolution.toLowerCase(), image_url: imageUri };
        } else {
          input = buildFalInput(model, prompt, duration, resolution, aspectRatio, audio);
        }
        const submit = await fetch(`https://queue.fal.run/${falEndpointId}`, {
          method: "POST",
          headers: { "Authorization": `Key ${falKey}`, "Content-Type": "application/json" },
          body: JSON.stringify(input),
        });
        const queued = await submit.json().catch(() => ({}));
        if (!submit.ok || typeof queued?.request_id !== "string") {
          throw new Error(typeof queued?.detail === "string" ? queued.detail : `fal.ai video queue failed (HTTP ${submit.status}).`);
        }
        const requestId = `fal_${queued.request_id}`;
        const { error: jobError } = await admin.from("ai_video_jobs").insert({
          request_id: requestId,
          user_id: authData.user.id,
          credit_source: "wallet",
          status: "IN_QUEUE",
          wallet_charge_id: charge.chargeId,
          duration_seconds: duration,
          provider: "fal.ai",
          model_id: falEndpointId,
          customer_price_paise: quote.amountPaise,
        });
        if (jobError) {
          try { await fetch(`https://queue.fal.run/${falEndpointId}/requests/${encodeURIComponent(queued.request_id)}/cancel`, { method: "PUT", headers: { "Authorization": `Key ${falKey}` } }); } catch (_) {}
          await admin.rpc("refund_bharat_saathi_wallet_credit", { p_charge_id: charge.chargeId });
          return json({ error: "Video job could not be saved. The request was canceled and wallet refund requested.", refund: true }, 500);
        }
        return json({
          ok: true, requestId, provider: "fal.ai", modelId, status: "IN_QUEUE",
          durationSeconds: duration, customerPriceInr: quote.finalInr,
          walletBalanceInr: (Number(charge.walletBalancePaise ?? 0) / 100).toFixed(2),
        }, 202);
      } catch (error) {
        await admin.rpc("refund_bharat_saathi_wallet_credit", { p_charge_id: charge.chargeId });
        const message = error instanceof Error ? error.message : "fal.ai could not start the video.";
        return json({ error: `Video could not be started: ${message}. Wallet refund has been requested.`, refund: true }, Number((error as any)?.status) || 502);
      }
    }

    const { data: charge, error: chargeError } = await admin.rpc("consume_bharat_saathi_wallet_custom_video", {
      p_user_id: authData.user.id,
      p_duration_seconds: duration,
      p_amount_paise: quote.amountPaise,
      p_model_id: modelId,
    });
    if (chargeError) return json({ error: "Wallet service is temporarily unavailable. No video was started." }, 503);
    if (!charge?.allowed) {
      return json({
        error: "आपके वॉलेट में इस वीडियो के लिए पर्याप्त बैलेंस नहीं है।",
        requiredAmountInr: (quote.amountPaise / 100).toFixed(2),
        walletBalanceInr: (Number(charge?.walletBalancePaise ?? 0) / 100).toFixed(2),
      }, 402);
    }

    let created: any;
    try {
      if (hasImageReference && !hasVideoReference) {
        const imagePath = await uploadMagicHourReference(referenceImageBase64, referenceImageMime, "image");
        created = await mhFetch("/v1/image-to-video", "POST", {
          name: `Bharat Saathi - ${model.display_name}`,
          end_seconds: duration, aspect_ratio: aspectRatio, resolution, model: modelId, audio,
          assets: { image_file_path: imagePath },
          style: { prompt },
        });
      } else {
        const references: Array<{ name: string; file_path: string }> = [];
        let referencePrompt = prompt;
        if (hasImageReference) {
          const imagePath = await uploadMagicHourReference(referenceImageBase64, referenceImageMime, "image");
          references.push({ name: "image1", file_path: imagePath });
          referencePrompt += " Use @image1 as the image reference.";
        }
        if (hasVideoReference) {
          const videoPath = await uploadMagicHourReference(referenceVideoBase64, referenceVideoMime, "video");
          references.push({ name: "video1", file_path: videoPath });
          referencePrompt += " Use @video1 as the video reference for movement and style.";
        }
        created = await mhFetch("/v1/text-to-video", "POST", {
          name: `Bharat Saathi - ${model.display_name}`,
          end_seconds: duration, aspect_ratio: aspectRatio, resolution, model: modelId, audio,
          ...(references.length ? { references } : {}),
          style: { prompt: referencePrompt },
        });
      }
      if (typeof created?.id !== "string" || !created.id) throw new Error("Magic Hour did not return a video project ID.");
    } catch (error) {
      await admin.rpc("refund_bharat_saathi_wallet_credit", { p_charge_id: charge.chargeId });
      const message = error instanceof Error ? error.message : "Magic Hour could not start the video.";
      return json({ error: `Video could not be started: ${message}. Wallet refund has been requested.`, refund: true }, Number((error as any)?.status) || 502);
    }

    const requestId = `mh_${created.id}`;
    const { error: insertError } = await admin.from("ai_video_jobs").insert({
      request_id: requestId,
      user_id: authData.user.id,
      credit_source: "wallet",
      status: "IN_QUEUE",
      wallet_charge_id: charge.chargeId,
      duration_seconds: duration,
      provider: "magic_hour",
      model_id: modelId,
      customer_price_paise: quote.amountPaise,
      provider_credits_estimated: quote.credits,
    });
    if (insertError) {
      try { await mhFetch(`/v1/video-projects/${encodeURIComponent(created.id)}`, "DELETE"); } catch (_) {}
      await admin.rpc("refund_bharat_saathi_wallet_credit", { p_charge_id: charge.chargeId });
      return json({ error: "Video job could not be saved. The generation was canceled and wallet refund requested.", refund: true }, 500);
    }
    return json({
      ok: true,
      requestId,
      provider: "magic_hour",
      modelId,
      status: "IN_QUEUE",
      durationSeconds: duration,
      customerPriceInr: quote.finalInr,
      walletBalanceInr: (Number(charge.walletBalancePaise ?? 0) / 100).toFixed(2),
    }, 202);
  }



  return json({ error: "Unsupported action." }, 400);
});