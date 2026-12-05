-- Store only a one-way hash for the private AI Teacher coupon.
create table if not exists public.ai_teacher_coupon_config (
  coupon_key text primary key,
  code_hash text not null,
  active boolean not null default true,
  updated_at timestamptz not null default now()
);
alter table public.ai_teacher_coupon_config enable row level security;
revoke all on public.ai_teacher_coupon_config from public, anon, authenticated;

insert into public.ai_teacher_coupon_config(coupon_key,code_hash,active)
values ('starter_month','93e64ace95f1e74a6e0dab0ddde02b505e3e711af08b2c18a975e6b9bcccaec9',true)
on conflict (coupon_key) do update
set code_hash=excluded.code_hash,active=true,updated_at=now();

alter table public.ai_teacher_coupon_redemptions
  drop constraint if exists ai_teacher_coupon_redemptions_coupon_code_check;
update public.ai_teacher_coupon_redemptions set coupon_code='starter_month';
alter table public.ai_teacher_coupon_redemptions
  add constraint ai_teacher_coupon_redemptions_coupon_code_check check (coupon_code='starter_month');

create or replace function public.apply_ai_teacher_coupon(p_coupon_code text)
returns table(plan_tier text, expires_at timestamptz)
language plpgsql security definer set search_path = ''
as $$
declare
  v_user uuid := auth.uid();
  v_code_hash text := encode(extensions.digest(convert_to(upper(trim(coalesce(p_coupon_code,''))),'UTF8'),'sha256'),'hex');
  v_expiry timestamptz;
  v_order text := 'coupon-' || gen_random_uuid()::text;
  v_existing public.ai_teacher_subscriptions%rowtype;
  v_expected_hash text;
begin
  if v_user is null then raise exception 'Authentication required'; end if;
  select code_hash into v_expected_hash from public.ai_teacher_coupon_config
  where coupon_key='starter_month' and active=true;
  if v_expected_hash is null or v_code_hash <> v_expected_hash then
    raise exception 'यह कूपन कोड मान्य नहीं है।';
  end if;
  select * into v_existing from public.ai_teacher_subscriptions where user_id=v_user for update;
  if found and v_existing.status='active' and v_existing.expires_at>now() then
    raise exception 'आपका AI Teacher सब्सक्रिप्शन पहले से सक्रिय है।';
  end if;
  insert into public.ai_teacher_coupon_redemptions(user_id,coupon_code,subscription_expires_at)
  values(v_user,'starter_month',now()+interval '1 month')
  on conflict(user_id) do nothing;
  if not found then raise exception 'यह कूपन इस अकाउंट पर पहले ही इस्तेमाल हो चुका है।'; end if;
  select subscription_expires_at into v_expiry from public.ai_teacher_coupon_redemptions where user_id=v_user;
  insert into public.ai_teacher_subscriptions(
    user_id,plan_tier,price_paise,daily_voice_seconds,status,starts_at,expires_at,
    billing_platform,order_id,purchase_token_hash,updated_at
  ) values(v_user,'starter',34900,300,'active',now(),v_expiry,'admin',v_order,null,now())
  on conflict(user_id) do update set
    plan_tier=excluded.plan_tier,price_paise=excluded.price_paise,
    daily_voice_seconds=excluded.daily_voice_seconds,status='active',
    starts_at=now(),expires_at=excluded.expires_at,billing_platform='admin',
    order_id=excluded.order_id,purchase_token_hash=null,updated_at=now();
  return query select 'starter'::text,v_expiry;
end;
$$;
revoke all on function public.apply_ai_teacher_coupon(text) from public, anon;
grant execute on function public.apply_ai_teacher_coupon(text) to authenticated;
