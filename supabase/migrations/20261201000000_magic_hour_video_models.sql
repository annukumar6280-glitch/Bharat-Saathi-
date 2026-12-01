create table if not exists public.ai_video_model_catalog (
  id uuid primary key default gen_random_uuid(),
  provider text not null,
  model_id text not null,
  display_name text not null,
  description text not null,
  supported_durations integer[] not null default '{}',
  supported_resolutions text[] not null default '{}',
  supported_aspect_ratios text[] not null default '{}',
  supports_audio boolean not null default false,
  audio_pricing_note text,
  starting_api_price_usd_per_second numeric(12,6),
  pricing_note text,
  source_url text,
  is_customer_enabled boolean not null default false,
  updated_at timestamptz not null default now(),
  generation_modes text[] not null default array['text_to_video'],
  commercial_use_note text,
  pricing_basis text not null default 'live_credit_estimate',
  unique(provider, model_id)
);

alter table public.ai_video_model_catalog
  add column if not exists generation_modes text[] not null default array['text_to_video'],
  add column if not exists commercial_use_note text,
  add column if not exists pricing_basis text not null default 'live_credit_estimate';

alter table public.ai_video_model_catalog enable row level security;
revoke all on public.ai_video_model_catalog from public, anon, authenticated;
grant all on public.ai_video_model_catalog to service_role;

alter table public.ai_video_jobs
  add column if not exists provider text not null default 'fal.ai',
  add column if not exists model_id text,
  add column if not exists customer_price_paise bigint,
  add column if not exists provider_credits_estimated integer,
  add column if not exists provider_credits_actual integer,
  add column if not exists storage_path text;

insert into storage.buckets (id,name,public,file_size_limit,allowed_mime_types)
values ('ai-generated-videos','ai-generated-videos',false,104857600,array['video/mp4'])
on conflict (id) do update set public=false, file_size_limit=104857600, allowed_mime_types=array['video/mp4'];

alter table public.ai_video_jobs drop constraint if exists ai_video_jobs_duration_seconds_check;
alter table public.ai_video_jobs add constraint ai_video_jobs_duration_seconds_check
  check (duration_seconds between 1 and 60);

alter table public.ai_wallet_generation_charges drop constraint if exists ai_wallet_generation_charges_duration_seconds_check;
alter table public.ai_wallet_generation_charges add constraint ai_wallet_generation_charges_duration_seconds_check
  check (duration_seconds between 0 and 60);

create or replace function public.consume_bharat_saathi_wallet_custom_video(
  p_user_id uuid,
  p_duration_seconds integer,
  p_amount_paise bigint,
  p_model_id text
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_wallet public.commerce_wallets%rowtype;
  v_charge uuid;
begin
  if coalesce(current_setting('request.jwt.claims', true)::jsonb->>'role','') <> 'service_role' then
    raise exception 'Service role required';
  end if;
  if p_duration_seconds < 1 or p_duration_seconds > 60 then
    raise exception 'Video duration must be between 1 and 60 seconds';
  end if;
  if p_amount_paise < 1 or p_amount_paise > 100000000 then
    raise exception 'Invalid video charge';
  end if;
  if p_model_id is null or length(p_model_id) > 100 then
    raise exception 'Invalid model';
  end if;

  insert into public.commerce_wallets(user_id) values(p_user_id)
  on conflict(user_id) do nothing;
  select * into v_wallet from public.commerce_wallets
  where user_id=p_user_id for update;

  if v_wallet.wallet_balance_paise < p_amount_paise then
    return jsonb_build_object(
      'allowed', false,
      'walletBalancePaise', v_wallet.wallet_balance_paise,
      'costPaise', p_amount_paise
    );
  end if;

  update public.commerce_wallets
  set wallet_balance_paise=wallet_balance_paise-p_amount_paise, updated_at=now()
  where user_id=p_user_id returning * into v_wallet;

  insert into public.ai_wallet_generation_charges(
    user_id,generation_type,duration_seconds,amount_paise
  ) values(p_user_id,'video',p_duration_seconds,p_amount_paise)
  returning id into v_charge;

  insert into public.commerce_wallet_ledger(
    user_id,entry_type,direction,amount_paise,reference_id,description
  ) values(
    p_user_id,'ai_video','debit',p_amount_paise,v_charge::text,
    'AI video generation: '||p_model_id||' ('||p_duration_seconds||' sec)'
  );

  return jsonb_build_object(
    'allowed',true,
    'chargeId',v_charge,
    'walletBalancePaise',v_wallet.wallet_balance_paise,
    'costPaise',p_amount_paise
  );
end;
$function$;

revoke all on function public.consume_bharat_saathi_wallet_custom_video(uuid,integer,bigint,text) from public, anon, authenticated;
grant execute on function public.consume_bharat_saathi_wallet_custom_video(uuid,integer,bigint,text) to service_role;

insert into public.ai_video_model_catalog
(provider,model_id,display_name,description,supported_durations,supported_resolutions,supported_aspect_ratios,supports_audio,audio_pricing_note,starting_api_price_usd_per_second,pricing_note,source_url,is_customer_enabled,generation_modes,commercial_use_note)
values
('gemini','gemini-omni-1.2-flash','Gemini Omni 1.2 Flash','Generate and refine short videos with natural dialogue, synced lip movement, strong reference following and consistent product or character details.',array( select generate_series(3,15) ),array['720p'],array['9:16','16:9'],false,'Native audio is included automatically; the Gemini API does not expose an audio-off toggle for this model.',0.070000,'Google lists approximately $0.07 per second at 720p; final customer price adds INR conversion and ₹2 per second.','https://ai.google.dev/gemini-api/docs/pricing',true,array['text_to_video'],'Gemini Omni video generation requires the paid Gemini API tier; free tier is not available.'),
('fal.ai','fal-ai/kling-video/v2.5-turbo/pro/text-to-video','Kling 2.5 Turbo Pro','Cinematic text-to-video with fluid motion and precise prompt following; good for dynamic scenes and product-style clips.',array[5,10],array[]::text[],array['9:16','16:9'],false,'This endpoint does not expose native audio generation.',0.070000,'Published fal.ai rate: $0.35 for 5 seconds, then $0.07 for each additional second.','https://fal.ai/models/fal-ai/kling-video/v2.5-turbo/pro/text-to-video',true,array['text_to_video'],'Use the connected fal.ai account and its applicable commercial terms.'),
('magic_hour','kling-2.6','Kling 2.6','Motion-heavy clips with strong action and camera control; useful for animating source images and dynamic scenes.',array[5,10],array['720p','1080p'],array['9:16','16:9','1:1'],false,'No native audio generation in the current Magic Hour workflow.',0.034000,'Starting API price; final credits depend on settings.','https://magichour.ai/models/kling-2-6',true,array['text_to_video'],'Commercial generation requires an eligible paid Magic Hour plan or credit pack.'),
('magic_hour','kling-3.0','Kling 3.0','Cinematic storytelling with strong motion and multi-shot scene control.',array( select generate_series(3,15) ),array['720p','1080p','4k'],array['9:16','16:9','1:1'],true,'Native audio is optional and adds credits.',0.045000,'Starting API price; final credits depend on settings.','https://magichour.ai/api',true,array['text_to_video'],'Commercial generation requires an eligible paid Magic Hour plan or credit pack.'),
('magic_hour','kling-4.0','Kling 4.0','Cinematic clips with image/video references, character continuity and optional audio.',array( select generate_series(3,30) ),array['720p','1080p'],array['9:16','16:9'],true,'Optional audio; estimate exact cost before generation.',null,'Price varies by duration, resolution and references; use live estimate.','https://magichour.ai/models/kling-4-0',true,array['text_to_video'],'Commercial generation requires an eligible paid Magic Hour plan or credit pack.'),
('magic_hour','ltx-2.5','LTX 2.5','Fast iteration with expressive faces and synchronized audio; suitable for rapid drafts and audio-video scenes.',array( select generate_series(1,60) ),array['480p','720p','1080p'],array['9:16','16:9','1:1'],true,'Audio toggle available; quote exact settings.',0.023000,'Starting API price; final credits depend on settings.','https://magichour.ai/api',true,array['text_to_video'],'Commercial generation requires an eligible paid Magic Hour plan or credit pack.'),
('magic_hour','minimax-h3','MiniMax H3','Reference-driven video with native synchronized audio; supports longer clips and real-person image animation.',array( select generate_series(1,30) ),array['480p','720p','1080p'],array['9:16','16:9','1:1'],true,'Native synchronized audio.',0.023000,'Starting API price; final credits depend on settings.','https://magichour.ai/api/minimax-h3',true,array['text_to_video'],'Commercial generation requires an eligible paid Magic Hour plan or credit pack.'),
('magic_hour','seedance-1.5','Seedance 1.5','Smooth, consistent movement with precise prompt following for short cinematic clips.',array( select generate_series(4,12) ),array['480p','720p','1080p'],array['9:16','16:9','1:1'],true,'Audio toggle available; audio may add credits.',0.028000,'Starting API price; final credits depend on settings.','https://magichour.ai/api',true,array['text_to_video'],'Commercial generation requires an eligible paid Magic Hour plan or credit pack.'),
('magic_hour','seedance-2.0','Seedance 2.0','Cinematic continuity, multimodal references, and stable motion for short narrative clips.',array( select generate_series(4,12) ),array['480p','720p','1080p'],array['9:16','16:9','1:1'],false,'Audio is not exposed in the current Magic Hour Seedance 2.0 workflow.',0.091000,'Starting API price; final credits depend on settings.','https://magichour.ai/models/seedance-2-0',true,array['text_to_video'],'Commercial generation requires an eligible paid Magic Hour plan or credit pack.'),
('magic_hour','seedance-2.0-fast','Seedance 2.0 Fast','Faster Seedance 2 generation for quicker iterations and short-form content.',array( select generate_series(4,15) ),array[]::text[],array['9:16','16:9','1:1'],true,'Confirm audio availability and exact cost through provider quote.',null,'Use live provider estimate; model-specific public starting price not confirmed.','https://magichour.ai/api',true,array['text_to_video'],'Commercial generation requires an eligible paid Magic Hour plan or credit pack.'),
('magic_hour','seedance-2.0-mini','Seedance 2.0 Mini','Lower-cost Seedance model for quick videos with consistent motion and style.',array( select generate_series(4,15) ),array['480p','720p'],array['9:16','16:9','1:1'],true,'Audio toggle available; provider documentation says no extra credits for audio.',0.045000,'Starting API price; final credits depend on settings.','https://magichour.ai/api',true,array['text_to_video'],'Commercial generation requires an eligible paid Magic Hour plan or credit pack.'),
('magic_hour','seedance-2.5','Seedance 2.5','Cinematic continuity and reference-to-video control for longer, consistent scenes.',array( select generate_series(4,30) ),array['480p','720p','1080p','4k'],array['9:16','16:9','1:1'],true,'Native audio is available; live quote varies by resolution and audio.',null,'Use live provider estimate; model-specific public starting price not confirmed.','https://magichour.ai/models',true,array['text_to_video'],'Commercial generation requires an eligible paid Magic Hour plan or credit pack.'),
('magic_hour','veo3.1','Veo 3.1','Premium realism, fine detail and prompt adherence for polished cinematic scenes.',array[4,6,8,16,24,32,40,48,56],array['720p','1080p'],array['9:16','16:9'],true,'Audio toggle available; audio adds credits.',0.091000,'Starting API price; final credits depend on settings.','https://magichour.ai/api',true,array['text_to_video'],'Commercial generation requires an eligible paid Magic Hour plan or credit pack.'),
('magic_hour','veo3.1-lite','Veo 3.1 Lite','Veo-style realism at a lower cost, useful for everyday promotional and cinematic clips.',array[4,6,8,16,24,32,40,48,56],array['720p','1080p'],array['9:16','16:9'],true,'Audio toggle available; audio adds credits.',0.045000,'Starting API price; final credits depend on settings.','https://magichour.ai/api',true,array['text_to_video'],'Commercial generation requires an eligible paid Magic Hour plan or credit pack.'),
('magic_hour','wan-2.2','Wan 2.2','Budget-friendly cinematic motion with strong camera and physics control.',array[3,4,5,6,7,8,9,10,15],array['480p','720p','1080p'],array['9:16','16:9','1:1'],false,'Native audio is not supported in this workflow.',0.023000,'Starting API price; final credits depend on settings.','https://magichour.ai/api',true,array['text_to_video'],'Commercial generation requires an eligible paid Magic Hour plan or credit pack.'),
('magic_hour','wan-3.0','Wan 3.0','Longer cinematic clips with native audio and start/end-frame control.',array( select generate_series(2,30) ),array['480p','720p','1080p'],array['9:16','16:9','1:1'],true,'Native audio is available.',0.045000,'Starting API price; final credits depend on settings.','https://magichour.ai/models/wan-3-0',true,array['text_to_video'],'Commercial generation requires an eligible paid Magic Hour plan or credit pack.')
on conflict(provider,model_id) do update set
 display_name=excluded.display_name,
 description=excluded.description,
 supported_durations=excluded.supported_durations,
 supported_resolutions=excluded.supported_resolutions,
 supported_aspect_ratios=excluded.supported_aspect_ratios,
 supports_audio=excluded.supports_audio,
 audio_pricing_note=excluded.audio_pricing_note,
 starting_api_price_usd_per_second=excluded.starting_api_price_usd_per_second,
 pricing_note=excluded.pricing_note,
 source_url=excluded.source_url,
 is_customer_enabled=excluded.is_customer_enabled,
 generation_modes=excluded.generation_modes,
 commercial_use_note=excluded.commercial_use_note,
 updated_at=now();
