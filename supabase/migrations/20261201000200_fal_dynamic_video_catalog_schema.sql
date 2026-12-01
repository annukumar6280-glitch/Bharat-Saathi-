alter table public.ai_video_model_catalog
  add column if not exists fal_input_schema jsonb;
create index if not exists ai_video_model_catalog_fal_enabled_idx
  on public.ai_video_model_catalog(provider, is_customer_enabled)
  where provider = 'fal.ai';