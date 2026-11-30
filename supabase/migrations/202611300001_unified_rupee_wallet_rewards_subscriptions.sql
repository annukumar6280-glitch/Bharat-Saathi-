-- Unified INR wallet, reward coins, generation charging and tiered AI Teacher voice quota.
-- All balances are server-controlled; clients may only read their own rows and redeem earned reward coins.

alter table public.commerce_wallets
  add column if not exists wallet_balance_paise bigint not null default 0 check (wallet_balance_paise >= 0),
  add column if not exists reward_coin_balance integer not null default 0 check (reward_coin_balance >= 0);

create table if not exists public.commerce_wallet_ledger (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  entry_type text not null check (entry_type in ('topup','ai_image','ai_video','ai_teacher_subscription','reward_conversion','referral_reward','rewarded_ad','refund','admin_adjustment')),
  direction text not null check (direction in ('credit','debit')),
  amount_paise bigint not null check (amount_paise > 0),
  reference_id text,
  description text not null default '',
  created_at timestamptz not null default now(),
  unique(user_id, entry_type, reference_id)
);
create index if not exists commerce_wallet_ledger_user_created_idx
  on public.commerce_wallet_ledger(user_id, created_at desc);

create table if not exists public.reward_coin_ledger (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  entry_type text not null check (entry_type in ('referral_reward','rewarded_ad','conversion','admin_adjustment')),
  direction text not null check (direction in ('credit','debit')),
  amount integer not null check (amount > 0),
  reference_id text,
  description text not null default '',
  created_at timestamptz not null default now(),
  unique(user_id, entry_type, reference_id)
);
create index if not exists reward_coin_ledger_user_created_idx
  on public.reward_coin_ledger(user_id, created_at desc);

create table if not exists public.wallet_payment_orders (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  provider text not null check (provider in ('google_play','razorpay','cashfree','upi')),
  provider_order_id text not null unique,
  amount_paise bigint not null check (amount_paise > 0),
  status text not null default 'pending' check (status in ('pending','verified','failed','refunded')),
  verified_at timestamptz,
  created_at timestamptz not null default now()
);
create index if not exists wallet_payment_orders_user_created_idx
  on public.wallet_payment_orders(user_id,created_at desc);
alter table public.wallet_payment_orders enable row level security;
drop policy if exists "Users read own wallet payment orders" on public.wallet_payment_orders;
create policy "Users read own wallet payment orders" on public.wallet_payment_orders
  for select to authenticated using ((select auth.uid())=user_id);
revoke all on public.wallet_payment_orders from anon,authenticated;
grant select on public.wallet_payment_orders to authenticated;
grant all on public.wallet_payment_orders to service_role;

create table if not exists public.ai_wallet_generation_charges (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  generation_type text not null check (generation_type in ('image','video')),
  duration_seconds integer not null default 0 check (duration_seconds in (0,5,10)),
  amount_paise bigint not null check (amount_paise > 0),
  status text not null default 'charged' check (status in ('charged','refunded')),
  created_at timestamptz not null default now(),
  refunded_at timestamptz
);
create index if not exists ai_wallet_generation_charges_user_created_idx
  on public.ai_wallet_generation_charges(user_id, created_at desc);

alter table public.ai_video_jobs
  add column if not exists wallet_charge_id uuid references public.ai_wallet_generation_charges(id),
  add column if not exists duration_seconds integer not null default 5 check (duration_seconds in (5,10));
alter table public.ai_video_jobs drop constraint if exists ai_video_jobs_credit_source_check;
alter table public.ai_video_jobs add constraint ai_video_jobs_credit_source_check
  check (credit_source in ('free','coins','wallet'));

create table if not exists public.ai_teacher_subscriptions (
  user_id uuid primary key references auth.users(id) on delete cascade,
  plan_tier text not null check (plan_tier in ('starter','premium','pro')),
  price_paise integer not null check (price_paise in (34900,49900,99900)),
  daily_voice_seconds integer not null check (daily_voice_seconds in (300,600,1200)),
  status text not null default 'pending' check (status in ('pending','active','expired','cancelled','refunded')),
  starts_at timestamptz,
  expires_at timestamptz,
  billing_platform text check (billing_platform in ('google_play','admin')),
  purchase_token_hash text,
  order_id text unique,
  updated_at timestamptz not null default now(),
  constraint ai_teacher_subscription_plan_values check (
    (plan_tier='starter' and price_paise=34900 and daily_voice_seconds=300) or
    (plan_tier='premium' and price_paise=49900 and daily_voice_seconds=600) or
    (plan_tier='pro' and price_paise=99900 and daily_voice_seconds=1200)
  )
);

alter table public.commerce_wallet_ledger enable row level security;
alter table public.reward_coin_ledger enable row level security;
alter table public.ai_wallet_generation_charges enable row level security;
alter table public.ai_teacher_subscriptions enable row level security;

drop policy if exists "Users read own rupee wallet ledger" on public.commerce_wallet_ledger;
create policy "Users read own rupee wallet ledger" on public.commerce_wallet_ledger
  for select to authenticated using ((select auth.uid())=user_id);
drop policy if exists "Users read own reward coin ledger" on public.reward_coin_ledger;
create policy "Users read own reward coin ledger" on public.reward_coin_ledger
  for select to authenticated using ((select auth.uid())=user_id);
drop policy if exists "Users read own AI generation charges" on public.ai_wallet_generation_charges;
create policy "Users read own AI generation charges" on public.ai_wallet_generation_charges
  for select to authenticated using ((select auth.uid())=user_id);
drop policy if exists "Users read own AI Teacher subscription" on public.ai_teacher_subscriptions;
create policy "Users read own AI Teacher subscription" on public.ai_teacher_subscriptions
  for select to authenticated using ((select auth.uid())=user_id);

revoke all on public.commerce_wallet_ledger, public.reward_coin_ledger, public.ai_wallet_generation_charges from anon, authenticated;
grant select on public.commerce_wallet_ledger, public.reward_coin_ledger, public.ai_wallet_generation_charges to authenticated;
revoke all on public.ai_teacher_subscriptions from anon, authenticated;
grant select on public.ai_teacher_subscriptions to authenticated;
grant select on public.commerce_wallets to authenticated;

create or replace function public.convert_reward_coins_to_wallet(p_coins integer)
returns table(reward_coin_balance integer, wallet_balance_paise bigint)
language plpgsql security definer set search_path = ''
as $$
declare v_user uuid := auth.uid(); v_wallet public.commerce_wallets%rowtype; v_rupees_paise bigint;
begin
  if v_user is null then raise exception 'Authentication required'; end if;
  if p_coins is null or p_coins < 100 or p_coins % 100 <> 0 then raise exception 'Coins must be converted in multiples of 100'; end if;
  v_rupees_paise := (p_coins::bigint / 10) * 100; -- 100 coins = ₹10
  select * into v_wallet from public.commerce_wallets where user_id=v_user for update;
  if not found then raise exception 'Wallet not found'; end if;
  if v_wallet.reward_coin_balance < p_coins then raise exception 'Insufficient reward coins'; end if;
  update public.commerce_wallets
    set reward_coin_balance=reward_coin_balance-p_coins,
        wallet_balance_paise=wallet_balance_paise+v_rupees_paise,
        updated_at=now()
    where user_id=v_user
    returning commerce_wallets.reward_coin_balance, commerce_wallets.wallet_balance_paise
    into reward_coin_balance, wallet_balance_paise;
  insert into public.reward_coin_ledger(user_id,entry_type,direction,amount,reference_id,description)
    values(v_user,'conversion','debit',p_coins,gen_random_uuid()::text,'Reward Coins converted to wallet balance');
  insert into public.commerce_wallet_ledger(user_id,entry_type,direction,amount_paise,reference_id,description)
    values(v_user,'reward_conversion','credit',v_rupees_paise,gen_random_uuid()::text,'Reward Coins converted to INR wallet');
  return next;
end;
$$;
revoke all on function public.convert_reward_coins_to_wallet(integer) from public, anon;
grant execute on function public.convert_reward_coins_to_wallet(integer) to authenticated;

create or replace function public.apply_bharat_saathi_referral_code(p_referral_code text)
returns uuid language plpgsql security definer set search_path = ''
as $$
declare
  v_user uuid := auth.uid();
  v_referrer uuid;
  v_existing uuid;
  v_email_confirmed timestamptz;
begin
  if v_user is null then raise exception 'Authentication required'; end if;
  select email_confirmed_at into v_email_confirmed from auth.users where id=v_user;
  if v_email_confirmed is null then raise exception 'Email verification is required before applying a referral code'; end if;
  select referred_by into v_existing from public.commerce_profiles where user_id=v_user for update;
  if not found then raise exception 'Commerce profile not found'; end if;
  if v_existing is not null then raise exception 'Referral code already applied'; end if;
  select user_id into v_referrer from public.commerce_profiles where upper(referral_code)=upper(trim(p_referral_code));
  if v_referrer is null then raise exception 'Referral code not found'; end if;
  if v_referrer=v_user then raise exception 'Self referral is not allowed'; end if;
  update public.commerce_profiles set referred_by=v_referrer, updated_at=now() where user_id=v_user;

  insert into public.commerce_wallets(user_id,reward_coin_balance) values(v_referrer,5)
    on conflict(user_id) do update set reward_coin_balance=public.commerce_wallets.reward_coin_balance+5,updated_at=now();
  insert into public.reward_coin_ledger(user_id,entry_type,direction,amount,reference_id,description)
    values(v_referrer,'referral_reward','credit',5,v_user::text,'Successful referral reward')
    on conflict(user_id,entry_type,reference_id) do nothing;

  insert into public.commerce_wallets(user_id,reward_coin_balance) values(v_user,5)
    on conflict(user_id) do update set reward_coin_balance=public.commerce_wallets.reward_coin_balance+5,updated_at=now();
  insert into public.reward_coin_ledger(user_id,entry_type,direction,amount,reference_id,description)
    values(v_user,'referral_reward','credit',5,v_referrer::text,'Welcome referral reward')
    on conflict(user_id,entry_type,reference_id) do nothing;

  return v_referrer;
end;
$$;
revoke all on function public.apply_bharat_saathi_referral_code(text) from public, anon;
grant execute on function public.apply_bharat_saathi_referral_code(text) to authenticated;

create or replace function public.credit_wallet_after_verified_payment(
  p_user_id uuid, p_provider text, p_provider_order_id text, p_amount_paise bigint
) returns bigint language plpgsql security definer set search_path = ''
as $
declare v_balance bigint;
begin
  if coalesce(current_setting('request.jwt.claims',true)::jsonb->>'role','') <> 'service_role' then
    raise exception 'Service role required';
  end if;
  if p_provider not in ('google_play','razorpay','cashfree','upi')
    or p_provider_order_id is null or length(p_provider_order_id)<8
    or p_amount_paise is null or p_amount_paise<100 then
    raise exception 'Invalid verified payment details';
  end if;
  insert into public.commerce_wallets(user_id) values(p_user_id) on conflict(user_id) do nothing;
  insert into public.wallet_payment_orders(user_id,provider,provider_order_id,amount_paise,status,verified_at)
    values(p_user_id,p_provider,p_provider_order_id,p_amount_paise,'verified',now())
    on conflict(provider_order_id) do nothing;
  if not found then
    select wallet_balance_paise into v_balance from public.commerce_wallets where user_id=p_user_id;
    return v_balance;
  end if;
  update public.commerce_wallets set wallet_balance_paise=wallet_balance_paise+p_amount_paise,updated_at=now()
    where user_id=p_user_id returning wallet_balance_paise into v_balance;
  insert into public.commerce_wallet_ledger(user_id,entry_type,direction,amount_paise,reference_id,description)
    values(p_user_id,'topup','credit',p_amount_paise,p_provider_order_id,'Verified wallet top-up via '||p_provider);
  return v_balance;
end;
$;
revoke all on function public.credit_wallet_after_verified_payment(uuid,text,text,bigint) from public,anon,authenticated;
grant execute on function public.credit_wallet_after_verified_payment(uuid,text,text,bigint) to service_role;

create or replace function public.consume_bharat_saathi_wallet_credit(
  p_user_id uuid, p_generation_type text, p_video_duration integer default 5
) returns jsonb language plpgsql security definer set search_path = ''
as $$
declare v_cost bigint; v_wallet public.commerce_wallets%rowtype; v_charge uuid;
begin
  if coalesce(current_setting('request.jwt.claims',true)::jsonb->>'role','') <> 'service_role' then
    raise exception 'Service role required';
  end if;
  if p_generation_type not in ('image','video') then raise exception 'Unsupported generation type'; end if;
  if p_generation_type='image' then
    v_cost:=600;
  else
    if p_video_duration not in (5,10) then raise exception 'Video duration must be 5 or 10 seconds'; end if;
    v_cost:=case when p_video_duration=5 then 5000 else 10000 end;
  end if;
  insert into public.commerce_wallets(user_id) values(p_user_id) on conflict(user_id) do nothing;
  select * into v_wallet from public.commerce_wallets where user_id=p_user_id for update;
  if v_wallet.wallet_balance_paise < v_cost then
    return jsonb_build_object('allowed',false,'walletBalancePaise',v_wallet.wallet_balance_paise,'costPaise',v_cost);
  end if;
  update public.commerce_wallets set wallet_balance_paise=wallet_balance_paise-v_cost,updated_at=now()
    where user_id=p_user_id returning * into v_wallet;
  insert into public.ai_wallet_generation_charges(user_id,generation_type,duration_seconds,amount_paise)
    values(p_user_id,p_generation_type,case when p_generation_type='video' then p_video_duration else 0 end,v_cost)
    returning id into v_charge;
  insert into public.commerce_wallet_ledger(user_id,entry_type,direction,amount_paise,reference_id,description)
    values(p_user_id,case when p_generation_type='image' then 'ai_image' else 'ai_video' end,'debit',v_cost,v_charge::text,
      case when p_generation_type='image' then 'AI image generation' else 'AI '||p_video_duration||' second video generation' end);
  return jsonb_build_object('allowed',true,'chargeId',v_charge,'walletBalancePaise',v_wallet.wallet_balance_paise,'costPaise',v_cost);
end;
$$;
revoke all on function public.consume_bharat_saathi_wallet_credit(uuid,text,integer) from public, anon, authenticated;
grant execute on function public.consume_bharat_saathi_wallet_credit(uuid,text,integer) to service_role;

create or replace function public.refund_bharat_saathi_wallet_credit(p_charge_id uuid)
returns boolean language plpgsql security definer set search_path = ''
as $$
declare v_charge public.ai_wallet_generation_charges%rowtype;
begin
  if coalesce(current_setting('request.jwt.claims',true)::jsonb->>'role','') <> 'service_role' then raise exception 'Service role required'; end if;
  select * into v_charge from public.ai_wallet_generation_charges where id=p_charge_id for update;
  if not found or v_charge.status='refunded' then return false; end if;
  update public.ai_wallet_generation_charges set status='refunded',refunded_at=now() where id=p_charge_id;
  update public.commerce_wallets set wallet_balance_paise=wallet_balance_paise+v_charge.amount_paise,updated_at=now()
    where user_id=v_charge.user_id;
  insert into public.commerce_wallet_ledger(user_id,entry_type,direction,amount_paise,reference_id,description)
    values(v_charge.user_id,'refund','credit',v_charge.amount_paise,p_charge_id::text,'Refund for failed AI generation')
    on conflict(user_id,entry_type,reference_id) do nothing;
  return true;
end;
$$;
revoke all on function public.refund_bharat_saathi_wallet_credit(uuid) from public, anon, authenticated;
grant execute on function public.refund_bharat_saathi_wallet_credit(uuid) to service_role;

create or replace function public.refund_ai_video_job(p_request_id text, p_user_id uuid)
returns void language plpgsql security definer set search_path = ''
as $$
declare v_job public.ai_video_jobs%rowtype;
begin
  if coalesce(current_setting('request.jwt.claims',true)::jsonb->>'role','') <> 'service_role' then raise exception 'Service role required'; end if;
  select * into v_job from public.ai_video_jobs where request_id=p_request_id and user_id=p_user_id for update;
  if not found or v_job.refunded_at is not null then return; end if;
  if v_job.wallet_charge_id is not null then
    perform public.refund_bharat_saathi_wallet_credit(v_job.wallet_charge_id);
  end if;
  update public.ai_video_jobs set status='FAILED',refunded_at=now()
    where request_id=p_request_id and user_id=p_user_id;
end;
$$;
revoke all on function public.refund_ai_video_job(text,uuid) from public, anon, authenticated;
grant execute on function public.refund_ai_video_job(text,uuid) to service_role;

create or replace function public.grant_rewarded_ad_coin(p_user_id uuid, p_ad_transaction_id text)
returns boolean language plpgsql security definer set search_path = ''
as $$
begin
  if coalesce(current_setting('request.jwt.claims',true)::jsonb->>'role','') <> 'service_role' then raise exception 'Service role required'; end if;
  if p_ad_transaction_id is null or length(p_ad_transaction_id)<8 then raise exception 'Invalid ad transaction id'; end if;
  insert into public.commerce_wallets(user_id) values(p_user_id) on conflict(user_id) do nothing;
  insert into public.reward_coin_ledger(user_id,entry_type,direction,amount,reference_id,description)
    values(p_user_id,'rewarded_ad','credit',1,p_ad_transaction_id,'Rewarded ad completed')
    on conflict(user_id,entry_type,reference_id) do nothing;
  if not found then return false; end if;
  update public.commerce_wallets set reward_coin_balance=reward_coin_balance+1,updated_at=now() where user_id=p_user_id;
  return true;
end;
$$;
revoke all on function public.grant_rewarded_ad_coin(uuid,text) from public, anon, authenticated;
grant execute on function public.grant_rewarded_ad_coin(uuid,text) to service_role;

create or replace function public.activate_ai_teacher_subscription(
  p_user_id uuid, p_plan_tier text, p_billing_platform text, p_order_id text, p_purchase_token_hash text
) returns void language plpgsql security definer set search_path = ''
as $$
declare v_price integer; v_seconds integer;
begin
  if coalesce(current_setting('request.jwt.claims',true)::jsonb->>'role','') <> 'service_role' then raise exception 'Service role required'; end if;
  select price_paise,daily_voice_seconds into v_price,v_seconds from (values
    ('starter',34900,300),('premium',49900,600),('pro',99900,1200)
  ) as plans(plan,price_paise,daily_voice_seconds) where plan=p_plan_tier;
  if v_price is null then raise exception 'Invalid subscription plan'; end if;
  insert into public.ai_teacher_subscriptions(user_id,plan_tier,price_paise,daily_voice_seconds,status,starts_at,expires_at,billing_platform,order_id,purchase_token_hash)
    values(p_user_id,p_plan_tier,v_price,v_seconds,'active',now(),now()+interval '1 month',p_billing_platform,p_order_id,p_purchase_token_hash)
    on conflict(user_id) do update set plan_tier=excluded.plan_tier,price_paise=excluded.price_paise,
      daily_voice_seconds=excluded.daily_voice_seconds,status='active',starts_at=now(),expires_at=now()+interval '1 month',
      billing_platform=excluded.billing_platform,order_id=excluded.order_id,purchase_token_hash=excluded.purchase_token_hash,updated_at=now();
end;
$$;
revoke all on function public.activate_ai_teacher_subscription(uuid,text,text,text,text) from public, anon, authenticated;
grant execute on function public.activate_ai_teacher_subscription(uuid,text,text,text,text) to service_role;

create or replace function public.purchase_ai_teacher_subscription(p_plan_tier text)
returns table(wallet_balance_paise bigint, plan_tier text, expires_at timestamptz)
language plpgsql security definer set search_path = ''
as $
declare
  v_user uuid:=auth.uid();
  v_price integer;
  v_seconds integer;
  v_order text:=gen_random_uuid()::text;
  v_wallet public.commerce_wallets%rowtype;
  v_expiry timestamptz;
begin
  if v_user is null then raise exception 'Authentication required'; end if;
  select price_paise,daily_voice_seconds into v_price,v_seconds from (values
    ('starter',34900,300),('premium',49900,600),('pro',99900,1200)
  ) as plans(plan,price_paise,daily_voice_seconds) where plan=p_plan_tier;
  if v_price is null then raise exception 'Invalid subscription plan'; end if;
  insert into public.commerce_wallets(user_id) values(v_user) on conflict(user_id) do nothing;
  select * into v_wallet from public.commerce_wallets where user_id=v_user for update;
  if v_wallet.wallet_balance_paise < v_price then
    raise exception 'वॉलेट में पर्याप्त बैलेंस नहीं है। पहले वॉलेट में पैसे जोड़ें।';
  end if;
  update public.commerce_wallets set wallet_balance_paise=wallet_balance_paise-v_price,updated_at=now()
    where user_id=v_user returning * into v_wallet;
  select greatest(coalesce(s.expires_at,now()),now()) into v_expiry
    from public.ai_teacher_subscriptions s where s.user_id=v_user;
  v_expiry:=coalesce(v_expiry,now())+interval '1 month';
  insert into public.ai_teacher_subscriptions(user_id,plan_tier,price_paise,daily_voice_seconds,status,starts_at,expires_at,billing_platform,order_id)
    values(v_user,p_plan_tier,v_price,v_seconds,'active',now(),v_expiry,'admin',v_order)
    on conflict(user_id) do update set plan_tier=excluded.plan_tier,price_paise=excluded.price_paise,
      daily_voice_seconds=excluded.daily_voice_seconds,status='active',starts_at=now(),expires_at=excluded.expires_at,
      billing_platform='admin',order_id=excluded.order_id,purchase_token_hash=null,updated_at=now();
  insert into public.commerce_wallet_ledger(user_id,entry_type,direction,amount_paise,reference_id,description)
    values(v_user,'ai_teacher_subscription','debit',v_price,v_order,'AI Teacher '||p_plan_tier||' monthly subscription');
  return query select v_wallet.wallet_balance_paise,p_plan_tier,v_expiry;
end;
$;
revoke all on function public.purchase_ai_teacher_subscription(text) from public,anon;
grant execute on function public.purchase_ai_teacher_subscription(text) to authenticated;
grant select on public.ai_teacher_subscriptions to service_role;
grant all on public.commerce_wallet_ledger, public.reward_coin_ledger, public.ai_wallet_generation_charges, public.ai_teacher_subscriptions to service_role;

-- Extend the existing daily voice quota to support Pro (20 minutes).
do $$
declare c record;
begin
  for c in select conname from pg_constraint
    where conrelid='public.ai_teacher_voice_usage'::regclass and contype='c'
      and pg_get_constraintdef(oid) ilike '%used_seconds%'
  loop execute format('alter table public.ai_teacher_voice_usage drop constraint %I',c.conname); end loop;
  for c in select conname from pg_constraint
    where conrelid='public.ai_teacher_voice_sessions'::regclass and contype='c'
      and pg_get_constraintdef(oid) ilike '%seconds%'
  loop execute format('alter table public.ai_teacher_voice_sessions drop constraint %I',c.conname); end loop;
end $$;
alter table public.ai_teacher_voice_usage add constraint ai_teacher_voice_usage_seconds_limit check (used_seconds>=0 and used_seconds<=1200);
alter table public.ai_teacher_voice_sessions add constraint ai_teacher_voice_sessions_seconds_limit check (seconds>0 and seconds<=1200);

create or replace function public.get_ai_teacher_voice_usage()
returns table(used_seconds integer, remaining_seconds integer, daily_limit_seconds integer, plan_tier text, plan_price_paise integer)
language sql stable security definer set search_path = ''
as $$
  with plan as (
    select s.plan_tier,s.price_paise,s.daily_voice_seconds
    from public.ai_teacher_subscriptions s
    where s.user_id=auth.uid() and s.status='active' and s.expires_at>now()
    limit 1
  ), limits as (
    select coalesce((select daily_voice_seconds from plan),300) as cap,
           coalesce((select plan_tier from plan),'free') as tier,
           coalesce((select price_paise from plan),0) as price
  ), usage as (
    select coalesce((select u.used_seconds from public.ai_teacher_voice_usage u
      where u.user_id=auth.uid() and u.usage_date=(timezone('Asia/Kolkata',now()))::date),0) as used
  )
  select least(usage.used,limits.cap),greatest(0,limits.cap-usage.used),limits.cap,limits.tier,limits.price
  from usage cross join limits;
$$;

create or replace function public.consume_ai_teacher_voice_seconds(p_seconds integer,p_session_id text)
returns table(accepted boolean,used_seconds integer,remaining_seconds integer,daily_limit_seconds integer)
language plpgsql security definer set search_path = ''
as $$
declare
  v_user uuid:=auth.uid();
  v_date date:=(timezone('Asia/Kolkata',now()))::date;
  v_cap integer;
  v_used integer;
  v_new boolean;
  v_add integer;
begin
  if v_user is null then raise exception 'Authentication required'; end if;
  if p_seconds is null or p_seconds<1 or p_seconds>1200 then raise exception 'Invalid voice usage duration'; end if;
  if p_session_id is null or length(p_session_id)<8 or length(p_session_id)>100 then raise exception 'Invalid voice session ID'; end if;
  select coalesce((select s.daily_voice_seconds from public.ai_teacher_subscriptions s
    where s.user_id=v_user and s.status='active' and s.expires_at>now()),300) into v_cap;
  insert into public.ai_teacher_voice_sessions(user_id,session_id,usage_date,seconds)
    values(v_user,p_session_id,v_date,p_seconds) on conflict(user_id,session_id) do nothing;
  v_new:=found;
  if v_new then
    insert into public.ai_teacher_voice_usage(user_id,usage_date,used_seconds)
      values(v_user,v_date,least(v_cap,p_seconds))
      on conflict(user_id,usage_date) do update
        set used_seconds=least(v_cap,public.ai_teacher_voice_usage.used_seconds+excluded.used_seconds),updated_at=now()
      returning public.ai_teacher_voice_usage.used_seconds into v_used;
  else
    select u.used_seconds into v_used from public.ai_teacher_voice_usage u where u.user_id=v_user and u.usage_date=v_date;
  end if;
  return query select v_new,coalesce(v_used,0),greatest(0,v_cap-coalesce(v_used,0)),v_cap;
end;
$$;
revoke all on function public.get_ai_teacher_voice_usage() from public, anon;
grant execute on function public.get_ai_teacher_voice_usage() to authenticated;
revoke all on function public.consume_ai_teacher_voice_seconds(integer,text) from public, anon;
grant execute on function public.consume_ai_teacher_voice_seconds(integer,text) to authenticated;
