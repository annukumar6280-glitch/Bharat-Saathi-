import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const MH_BASE = "https://api.magichour.ai";
const DEFAULT_USD_INR = 92.2452;
const DEFAULT_USD_PER_CREDIT = 0.0025; // $1 / 400 credits, public credit-pack rate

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

async function getQuote(modelId: string, duration: number, resolution: string, audio: boolean) {
  const params = new URLSearchParams({
    tool: "text-to-video",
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
  };
}

async function handleStatus(body: Record<string, unknown>, userId: string, admin: ReturnType<typeof createClient>): Promise<Response> {
    const requestId = typeof body.requestId === "string" ? body.requestId : "";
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
    const { data, error } = await admin.from("ai_video_model_catalog")
      .select("provider,model_id,display_name,description,supported_durations,supported_resolutions,supported_aspect_ratios,supports_audio,audio_pricing_note,is_customer_enabled,generation_modes")
      .eq("is_customer_enabled", true)
      .order("provider", { ascending: true })
      .order("display_name", { ascending: true });
    if (error) return json({ error: "Video model catalog is temporarily unavailable." }, 503);
    return json({ ok: true, models: (data ?? []).map(toCustomerModel), count: data?.length ?? 0 });
  }

  const modelId = typeof body.modelId === "string" ? body.modelId : "";
  const duration = Number(body.durationSeconds);
  const resolution = typeof body.resolution === "string" ? body.resolution : "720p";
  const audio = body.audio === true;
  if (!modelId || !validDuration(duration)) return json({ error: "Choose a valid model and video duration." }, 400);

  const { data: model, error: modelError } = await admin.from("ai_video_model_catalog")
    .select("provider,model_id,display_name,supported_durations,supported_resolutions,supported_aspect_ratios,supports_audio,is_customer_enabled")
    .eq("provider", "magic_hour")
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
      const q = await getQuote(modelId, duration, resolution, audio);
      return json({
        ok: true,
        modelId,
        durationSeconds: duration,
        resolution,
        audio,
        customerPriceInr: q.finalInr,
        customerPriceDisplay: `₹${q.finalInr.toFixed(2)}`,
        // Provider credit count and API cost are deliberately not returned to customers.
      });
    } catch (error) {
      const message = error instanceof Error ? error.message : "Could not estimate video price.";
      return json({ error: message }, Number((error as any)?.status) || 502);
    }
  }

  if (action === "generate") {
    if (Deno.env.get("MAGIC_HOUR_COMMERCIAL_READY") !== "true") {
      return json({
        error: "Magic Hour public/commercial generation is not enabled yet. Confirm a paid plan or credit pack with commercial-use rights, then set MAGIC_HOUR_COMMERCIAL_READY=true in Supabase Secrets.",
      }, 403);
    }
    const prompt = typeof body.prompt === "string" ? body.prompt.trim() : "";
    if (!prompt || prompt.length > 20000) return json({ error: "Enter a video prompt (maximum 20,000 characters)." }, 400);
    const aspectRatio = typeof body.aspectRatio === "string" ? body.aspectRatio : "9:16";
    if (!["9:16", "16:9", "1:1"].includes(aspectRatio) || (Array.isArray(model.supported_aspect_ratios) && !model.supported_aspect_ratios.includes(aspectRatio))) {
      return json({ error: "This aspect ratio is not supported by the selected model." }, 400);
    }

    let quote: Awaited<ReturnType<typeof getQuote>>;
    try {
      quote = await getQuote(modelId, duration, resolution, audio);
    } catch (error) {
      const message = error instanceof Error ? error.message : "Could not estimate video price.";
      return json({ error: message }, Number((error as any)?.status) || 502);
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
      created = await mhFetch("/v1/text-to-video", "POST", {
        name: `Bharat Saathi - ${model.display_name}`,
        end_seconds: duration,
        aspect_ratio: aspectRatio,
        resolution,
        model: modelId,
        audio,
        style: { prompt },
      });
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