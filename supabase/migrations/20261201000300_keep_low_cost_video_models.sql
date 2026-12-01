-- Keep only the ten lowest-cost video model options visible to customers.
-- This disables, rather than deletes, other catalog rows so job history and model metadata remain intact.
update public.ai_video_model_catalog
set is_customer_enabled = (
  (provider = 'magic_hour' and model_id in (
    'ltx-2.5',
    'minimax-h3',
    'seedance-1.5',
    'kling-3.0',
    'seedance-2.0-mini',
    'veo3.1-lite',
    'wan-3.0'
  ))
  or
  (provider = 'fal.ai' and model_id in (
    'heygen/heygen-video/text-to-video',
    'minimax/h3-max-turbo/text-to-video',
    'xai/grok-imagine-video/text-to-video'
  ))
);
