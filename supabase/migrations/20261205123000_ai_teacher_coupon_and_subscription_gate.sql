create table if not exists public.ai_teacher_coupon_redemptions (
  user_id uuid primary key references auth.users(id) on delete cascade,
  coupon_code text not null check (coupon_code = 'BHARAT349'),
  redeemed_at timestamptz not null default now(),
  subscription_expires_at timestamptz not null
);
alter table public.ai_teacher_coupon_redemptions enable row level security;
revoke all on public.ai_teacher_coupon_redemptions from public, anon, authenticated;

create or replace function public.apply_ai_teacher_coupon(p_coupon_code text)
returns table(plan_tier text, expires_at timestamptz)
language plpgsql security definer set search_path = ''
as $$
declare
  v_user uuid := auth.uid();
  v_code text := upper(trim(coalesce(p_coupon_code, '')));
  v_expiry timestamptz;
  v_order text := 'coupon-BHARAT349-' || gen_random_uuid()::text;
  v_existing public.ai_teacher_subscriptions%rowtype;
begin
  if v_user is null then raise exception 'Authentication required'; end if;
  if v_code <> 'BHARAT349' then raise exception 'यह कूपन कोड मान्य नहीं है।'; end if;

  select * into v_existing from public.ai_teacher_subscriptions where user_id = v_user for update;
  if found and v_existing.status = 'active' and v_existing.expires_at > now() then
    raise exception 'आपका AI Teacher सब्सक्रिप्शन पहले से सक्रिय है।';
  end if;

  insert into public.ai_teacher_coupon_redemptions(user_id, coupon_code, subscription_expires_at)
  values (v_user, 'BHARAT349', now() + interval '1 month')
  on conflict (user_id) do nothing;
  if not found then raise exception 'यह कूपन इस अकाउंट पर पहले ही इस्तेमाल हो चुका है।'; end if;

  select subscription_expires_at into v_expiry
  from public.ai_teacher_coupon_redemptions where user_id = v_user;

  insert into public.ai_teacher_subscriptions(
    user_id, plan_tier, price_paise, daily_voice_seconds, status,
    starts_at, expires_at, billing_platform, order_id, purchase_token_hash, updated_at
  ) values (
    v_user, 'starter', 34900, 300, 'active',
    now(), v_expiry, 'admin', v_order, null, now()
  )
  on conflict (user_id) do update set
    plan_tier = excluded.plan_tier, price_paise = excluded.price_paise,
    daily_voice_seconds = excluded.daily_voice_seconds, status = 'active',
    starts_at = now(), expires_at = excluded.expires_at,
    billing_platform = 'admin', order_id = excluded.order_id,
    purchase_token_hash = null, updated_at = now();

  return query select 'starter'::text, v_expiry;
end;
$$;
revoke all on function public.apply_ai_teacher_coupon(text) from public, anon;
grant execute on function public.apply_ai_teacher_coupon(text) to authenticated;
