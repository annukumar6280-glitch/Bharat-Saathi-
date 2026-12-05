-- Enforce one active AI Teacher subscription per user and update reward economics.
-- 100 Reward Coins now convert to INR 5; each successful referral rewards only the referrer with 100 coins.

create or replace function public.purchase_ai_teacher_subscription(p_plan_tier text)
returns table(wallet_balance_paise bigint, plan_tier text, expires_at timestamptz)
language plpgsql security definer set search_path = ''
as $$
declare
  v_user uuid := auth.uid();
  v_price integer;
  v_seconds integer;
  v_order text := gen_random_uuid()::text;
  v_wallet public.commerce_wallets%rowtype;
  v_subscription public.ai_teacher_subscriptions%rowtype;
  v_expiry timestamptz;
begin
  if v_user is null then raise exception 'Authentication required'; end if;

  select price_paise, daily_voice_seconds into v_price, v_seconds
  from (values ('starter',34900,300),('premium',49900,600),('pro',99900,1200))
    as plans(plan,price_paise,daily_voice_seconds)
  where plan = p_plan_tier;
  if v_price is null then raise exception 'Invalid subscription plan'; end if;

  insert into public.commerce_wallets(user_id) values(v_user)
    on conflict(user_id) do nothing;
  -- Serializes concurrent purchase attempts for this user.
  select * into v_wallet from public.commerce_wallets
    where user_id = v_user for update;

  select * into v_subscription from public.ai_teacher_subscriptions
    where user_id = v_user for update;
  if found and v_subscription.status = 'active'
      and v_subscription.expires_at > now() then
    raise exception 'आपका AI Teacher सब्सक्रिप्शन पहले से सक्रिय है। मौजूदा प्लान की अवधि पूरी होने के बाद ही नया प्लान ले सकते हैं।';
  end if;

  if v_wallet.wallet_balance_paise < v_price then
    raise exception 'वॉलेट में पर्याप्त बैलेंस नहीं है। पहले वॉलेट में पैसे जोड़ें।';
  end if;

  update public.commerce_wallets
    set wallet_balance_paise = wallet_balance_paise - v_price, updated_at = now()
    where user_id = v_user returning * into v_wallet;

  v_expiry := now() + interval '1 month';
  insert into public.ai_teacher_subscriptions(
    user_id,plan_tier,price_paise,daily_voice_seconds,status,starts_at,expires_at,
    billing_platform,order_id,purchase_token_hash,updated_at
  ) values (
    v_user,p_plan_tier,v_price,v_seconds,'active',now(),v_expiry,'admin',v_order,null,now()
  )
  on conflict(user_id) do update set
    plan_tier=excluded.plan_tier,price_paise=excluded.price_paise,
    daily_voice_seconds=excluded.daily_voice_seconds,status='active',
    starts_at=excluded.starts_at,expires_at=excluded.expires_at,
    billing_platform='admin',order_id=excluded.order_id,
    purchase_token_hash=null,updated_at=now();

  insert into public.commerce_wallet_ledger(
    user_id,entry_type,direction,amount_paise,reference_id,description
  ) values (
    v_user,'ai_teacher_subscription','debit',v_price,v_order,
    'AI Teacher '||p_plan_tier||' monthly subscription'
  );
  return query select v_wallet.wallet_balance_paise,p_plan_tier,v_expiry;
end;
$$;
revoke all on function public.purchase_ai_teacher_subscription(text) from public,anon;
grant execute on function public.purchase_ai_teacher_subscription(text) to authenticated;

create or replace function public.convert_reward_coins_to_wallet(p_coins integer)
returns table(reward_coin_balance integer, wallet_balance_paise bigint)
language plpgsql security definer set search_path = ''
as $$
declare
  v_user uuid := auth.uid();
  v_reward_balance integer;
  v_wallet_balance bigint;
  v_rupees_paise bigint;
begin
  if v_user is null then raise exception 'Authentication required'; end if;
  if p_coins is null or p_coins < 100 or p_coins % 100 <> 0 then
    raise exception 'Coins must be converted in multiples of 100';
  end if;
  v_rupees_paise := (p_coins::bigint / 100) * 500; -- 100 coins = ₹5

  ;
  insert into public.reward_coin_wallets(user_id) values(v_user)
    on conflict(user_id) do nothing;
  select balance into v_reward_balance from public.reward_coin_wallets
    where user_id=v_user for update;
  if v_reward_balance < p_coins then raise exception 'Insufficient reward coins'; end if;
  update public.reward_coin_wallets set balance=balance-p_coins,updated_at=now()
    where user_id=v_user returning balance into v_reward_balance;
  insert into public.commerce_wallets(user_id) values(v_user)
    on conflict(user_id) do nothing;
  update public.commerce_wallets
    set wallet_balance_paise=wallet_balance_paise+v_rupees_paise,updated_at=now()
    where user_id=v_user returning wallet_balance_paise into v_wallet_balance;
  insert into public.reward_coin_ledger(user_id,entry_type,direction,amount,reference_id,description)
    values(v_user,'conversion','debit',p_coins,gen_random_uuid()::text,'Reward Coins converted to INR wallet');
  insert into public.commerce_wallet_ledger(user_id,entry_type,direction,amount_paise,reference_id,description)
    values(v_user,'reward_conversion','credit',v_rupees_paise,gen_random_uuid()::text,'100 Reward Coins = ₹5');
  return query select v_reward_balance,v_wallet_balance;
end;
$$;
revoke all on function public.convert_reward_coins_to_wallet(integer) from public,anon;
grant execute on function public.convert_reward_coins_to_wallet(integer) to authenticated;

create or replace function public.apply_bharat_saathi_referral_code(p_referral_code text)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  v_user uuid := auth.uid();
  v_referrer uuid;
  v_existing uuid;
  v_email_confirmed timestamptz;
  v_ledger_id uuid;
begin
  if v_user is null then raise exception 'Authentication required'; end if;
  select email_confirmed_at into v_email_confirmed from auth.users where id=v_user;
  if v_email_confirmed is null then
    raise exception 'Email verification is required before applying a referral code';
  end if;
  select referred_by into v_existing from public.commerce_profiles
    where user_id=v_user for update;
  if not found then raise exception 'Commerce profile not found'; end if;
  if v_existing is not null then raise exception 'Referral code already applied'; end if;
  select user_id into v_referrer from public.commerce_profiles
    where upper(referral_code)=upper(trim(p_referral_code));
  if v_referrer is null then raise exception 'Referral code not found'; end if;
  if v_referrer=v_user then raise exception 'Self referral is not allowed'; end if;

  update public.commerce_profiles set referred_by=v_referrer,updated_at=now()
    where user_id=v_user;

  insert into public.reward_coin_ledger(
    user_id,entry_type,direction,amount,reference_id,description
  ) values (
    v_referrer,'referral_reward','credit',100,v_user::text,'Successful referral reward'
  )
  on conflict(user_id,entry_type,reference_id) do nothing
  returning id into v_ledger_id;

  if v_ledger_id is not null then
    insert into public.reward_coin_wallets(user_id,balance)
      values(v_referrer,100)
      on conflict(user_id) do update
        set balance=public.reward_coin_wallets.balance+100,updated_at=now();
  end if;

  -- No signup bonus is issued to the newly referred account.
  return v_referrer;
end;
$$;
revoke all on function public.apply_bharat_saathi_referral_code(text) from public,anon;
grant execute on function public.apply_bharat_saathi_referral_code(text) to authenticated;
