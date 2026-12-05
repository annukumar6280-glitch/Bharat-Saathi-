import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import CryptoJS from "npm:crypto-js@4.2.0";

Deno.serve(async (req: Request) => {
  if (req.method !== "GET") return new Response("Method not allowed", { status: 405 });
  const secret = Deno.env.get("UNITY_ADS_S2S_SECRET");
  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!secret || !supabaseUrl || !serviceKey) {
    return new Response("Reward callback is not configured", { status: 503 });
  }
  const url = new URL(req.url);
  const params = Object.fromEntries(url.searchParams.entries());
  const sid = params.sid ?? "";
  const oid = params.oid ?? "";
  const receivedHmac = (params.hmac ?? "").toLowerCase();
  if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(sid) ||
      !/^[a-zA-Z0-9_-]{8,200}$/.test(oid) || !/^[0-9a-f]{32}$/.test(receivedHmac)) {
    return new Response("Invalid callback parameters", { status: 400 });
  }
  const signedPayload = Object.keys(params).filter((key) => key !== "hmac").sort()
    .map((key) => `${key}=${params[key]}`).join(",");
  const expectedHmac = CryptoJS.HmacMD5(signedPayload, secret).toString(CryptoJS.enc.Hex).toLowerCase();
  if (expectedHmac !== receivedHmac) return new Response("Invalid callback signature", { status: 403 });

  const grant = await fetch(`${supabaseUrl}/rest/v1/rpc/grant_rewarded_ad_coin`, {
    method: "POST",
    headers: { "apikey": serviceKey, "Authorization": `Bearer ${serviceKey}`, "Content-Type": "application/json" },
    body: JSON.stringify({ p_user_id: sid, p_ad_transaction_id: oid }),
  });
  if (!grant.ok) return new Response("Reward credit failed", { status: 500 });
  const credited = await grant.json();
  if (credited !== true) return new Response("Duplicate ad transaction", { status: 400 });
  return new Response("1", { status: 200, headers: { "Content-Type": "text/plain" } });
});