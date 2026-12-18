-- ===== التحكم الشامل للمايستر الأكبر =====
-- 1) إعدادات اللعبة والموقع
create table if not exists game_settings (
  key text primary key, value numeric, txt text, label text not null, grp text not null, sort int not null default 0,
  min_v numeric, max_v numeric, updated_at timestamptz not null default now());
alter table game_settings enable row level security;
revoke all on game_settings from anon, authenticated;

insert into game_settings (key, value, label, grp, sort, min_v, max_v) values
 ('start_treasury', 350, 'خزينة اللاعب الجديد (نجوم)', 'economy', 1, 0, 100000),
 ('start_peasants', 10, 'الفلاحون المسلحون للاعب الجديد', 'economy', 2, 0, 1000),
 ('daily_reward', 70, 'مكافأة الدخول اليومي (نجوم)', 'economy', 3, 0, 10000),
 ('daily_reward_7', 98, 'مكافأة اليوم السابع (نجوم)', 'economy', 4, 0, 10000),
 ('castle_income', 245, 'دخل القلعة اليومي للعائلة (نجوم)', 'economy', 5, 0, 100000),
 ('articles_per_day', 5, 'أقصى عدد مقالات في اليوم', 'articles', 1, 1, 50),
 ('articles_rewarded_per_day', 2, 'مقالات تُكافأ في اليوم', 'articles', 2, 0, 50),
 ('min_words', 150, 'أقل عدد كلمات للمكافأة', 'articles', 3, 10, 5000),
 ('article_reward', 49, 'مكافأة المقال (نجوم)', 'articles', 4, 0, 10000),
 ('article_influence', 10, 'نفوذ المقال', 'articles', 5, 0, 1000),
 ('topic_reward', 98, 'مكافأة مقال موضوع الأسبوع (نجوم)', 'articles', 6, 0, 10000),
 ('topic_influence', 20, 'نفوذ مقال موضوع الأسبوع', 'articles', 7, 0, 1000),
 ('like_reward', 7, 'مكافأة الإعجاب للكاتب (نجوم)', 'articles', 8, 0, 1000),
 ('like_influence', 3, 'نفوذ الإعجاب', 'articles', 9, 0, 100),
 ('max_rewarded_likes', 10, 'إعجابات تُكافأ لكل مقال', 'articles', 10, 0, 1000),
 ('read_reward', 1, 'مكافأة القراءة للكاتب (نجوم)', 'articles', 11, 0, 100),
 ('max_rewarded_reads', 50, 'قراءات تُكافأ لكل مقال', 'articles', 12, 0, 10000),
 ('attack_cost', 14, 'كلفة تحريك الجيش (نجوم)', 'war', 1, 0, 10000),
 ('attacks_per_day', 5, 'أقصى عدد هجمات في اليوم', 'war', 2, 1, 100),
 ('loot_pct', 10, 'نسبة الغنيمة من خزينة المهزوم %', 'war', 3, 0, 100),
 ('protect_days', 3, 'حماية اللاعب الجديد (أيام)', 'war', 4, 0, 60),
 ('spies_per_day', 3, 'مهمات التجسس في اليوم', 'war', 5, 0, 50),
 ('threat_min', 600, 'أقل قوة للتهديد', 'threats', 1, 0, 10000000),
 ('threat_max', 1000, 'أعلى قوة للتهديد', 'threats', 2, 0, 10000000),
 ('threat_influence', 10, 'نفوذ صدّ التهديد', 'threats', 3, 0, 1000),
 ('threat_days_min', 11, 'أقل مدة بين تهديدين (أيام)', 'threats', 4, 1, 365),
 ('threat_days_max', 17, 'أطول مدة بين تهديدين (أيام)', 'threats', 5, 1, 365),
 ('gift_wood', 10, 'حد إرسال الخشب في اليوم', 'gifts', 1, 0, 10000),
 ('gift_iron', 5, 'حد إرسال الحديد في اليوم', 'gifts', 2, 0, 10000),
 ('gift_grain', 10, 'حد إرسال الحبوب في اليوم', 'gifts', 3, 0, 10000),
 ('gift_horses', 1, 'حد إرسال الخيول في اليوم', 'gifts', 4, 0, 10000),
 ('watch_per_player', 40, 'هدف حرس الليل لكل لاعب', 'gifts', 5, 1, 10000),
 ('maester_mail_per_day', 10, 'رسائل اللاعب إلى المايستر في اليوم', 'gifts', 6, 1, 100),
 ('maintenance', 0, 'إغلاق الموقع للصيانة', 'site', 1, 0, 1),
 ('signups_open', 1, 'التسجيل مفتوح', 'site', 2, 0, 1),
 ('battles_open', 1, 'المعارك والتجسس مفتوحة', 'site', 3, 0, 1)
on conflict (key) do nothing;
insert into game_settings (key, txt, label, grp, sort) values
 ('maintenance_msg', 'المايستر الأكبر يرمّم أسوار القلعة. عد بعد قليل.', 'رسالة الصيانة', 'site', 4),
 ('welcome_msg', '', 'رسالة ترحيب تصل لكل لاعب جديد (فارغة = لا رسالة)', 'site', 5)
on conflict (key) do nothing;

create or replace function gs(k text) returns numeric
language sql stable security definer set search_path = public as $$ select value from game_settings where key = k $$;
create or replace function gst(k text) returns text
language sql stable security definer set search_path = public as $$ select coalesce(txt, '') from game_settings where key = k $$;

create or replace function site_status() returns json
language sql stable security definer set search_path = public as $$
  select json_build_object('maintenance', gs('maintenance') = 1, 'msg', gst('maintenance_msg'),
                           'signups_open', gs('signups_open') = 1, 'battles_open', gs('battles_open') = 1) $$;

create or replace function assert_open(p_battle boolean default false) returns void
language plpgsql stable security definer set search_path = public as $$
begin
  if is_admin() then return; end if;
  if gs('maintenance') = 1 then raise exception 'الموقع مغلق للصيانة الآن'; end if;
  if p_battle and gs('battles_open') = 0 then raise exception 'أوقف المايستر الأكبر المعارك والتجسس مؤقتاً'; end if;
end $$;

create or replace function admin_settings() returns setof game_settings
language plpgsql stable security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  return query select * from game_settings order by grp, sort;
end $$;

create or replace function admin_set_setting(p_key text, p_value numeric, p_txt text) returns void
language plpgsql security definer set search_path = public as $$
declare s game_settings;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  select * into s from game_settings where key = p_key for update;
  if not found then raise exception 'إعداد غير موجود'; end if;
  if s.txt is not null or p_txt is not null and s.value is null then
    update game_settings set txt = left(coalesce(p_txt, ''), 2000), updated_at = now() where key = p_key;
  else
    if p_value is null or p_value < coalesce(s.min_v, p_value) or p_value > coalesce(s.max_v, p_value) then
      raise exception '«%»: القيمة بين % و %', s.label, s.min_v, s.max_v;
    end if;
    update game_settings set value = p_value, updated_at = now() where key = p_key;
  end if;
  if p_key = 'threat_min' and p_value > gs('threat_max') then raise exception 'أقل قوة للتهديد أكبر من أعلى قوة'; end if;
  if p_key = 'threat_max' and p_value < gs('threat_min') then raise exception 'أعلى قوة للتهديد أصغر من أقل قوة'; end if;
  if p_key = 'threat_days_min' and p_value > gs('threat_days_max') then raise exception 'أقل مدة أطول من أطول مدة'; end if;
  if p_key = 'threat_days_max' and p_value < gs('threat_days_min') then raise exception 'أطول مدة أقصر من أقل مدة'; end if;
  insert into activity_log (user_id, user_name, kind, body)
    values (auth.uid(), 'المايستر الأكبر', 'admin', 'غيّر «' || s.label || '» إلى ' || case when s.grp = 'site' and s.value is not null then case when p_value = 1 then 'نعم' else 'لا' end else coalesce(p_value::text, '«' || left(p_txt, 60) || '»') end);
end $$;

create or replace function admin_set_unit(p_code text, p_price bigint, p_attack bigint, p_defense bigint, p_max int) returns void
language plpgsql security definer set search_path = public as $$
declare u units;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  select * into u from units where code = p_code for update;
  if not found then raise exception 'وحدة غير موجودة'; end if;
  if p_price < 1 or p_attack < 0 or p_defense < 0 or (p_max is not null and p_max < 0) then raise exception 'قيم غير صحيحة'; end if;
  update units set price_stars = p_price, attack = p_attack, defense = p_defense, max_per_player = p_max where code = p_code;
  insert into activity_log (user_id, user_name, kind, body) values (auth.uid(), 'المايستر الأكبر', 'admin',
    'عدّل «' || u.name_ar || '»: السعر ' || p_price || ' نجمة، الهجوم ' || p_attack || '، الدفاع ' || p_defense || coalesce('، الحد ' || p_max, ''));
end $$;

-- 2) سجل كل ما يحدث
create table if not exists activity_log (
  id bigserial primary key, at timestamptz not null default now(),
  user_id uuid, user_name text, kind text not null, body text not null);
create index if not exists activity_log_at on activity_log (at desc);
create index if not exists activity_log_user on activity_log (user_id, at desc);
alter table activity_log enable row level security;
revoke all on activity_log from anon, authenticated;

create or replace function log_act(p_user uuid, p_kind text, p_body text) returns void
language sql security definer set search_path = public as $$
  insert into activity_log (user_id, user_name, kind, body)
  values (p_user, (select username from profiles where id = p_user), p_kind, p_body) $$;

create or replace function trg_log() returns trigger
language plpgsql security definer set search_path = public as $$
declare x text; n text; f text;
begin
  if TG_TABLE_NAME = 'profiles' then
    if new.is_admin then return new; end if;
    select name_ar into f from families where code = new.family_code;
    perform log_act(new.id, 'join', 'سجّل في الموقع وانضم إلى ' || coalesce(f, '—'));
  elsif TG_TABLE_NAME = 'articles' then
    perform log_act(new.author_id, 'article', 'نشر مقالاً: «' || new.title || '» (' || new.word_count || ' كلمة، مكافأة ' || new.reward_stars || ' نجمة)');
  elsif TG_TABLE_NAME = 'battles' then
    perform log_act(new.attacker_id, 'battle', 'هاجم ' || new.defender_name || ' و' || case when new.attacker_won then 'انتصر' else 'هُزم' end
      || ' (هجوم ' || new.attack_power || ' / دفاع ' || new.defense_power || coalesce('، غنيمة ' || nullif(new.loot_stars, 0) || ' نجمة', '') || ')');
  elsif TG_TABLE_NAME = 'spy_missions' then
    perform log_act(new.spy_id, 'spy', 'أرسل ' || new.sent || ' جاسوس إلى ' || new.castle_name || ' و' || case when new.success then 'نجحت المهمة' else 'فشلت المهمة' end);
  elsif TG_TABLE_NAME = 'resource_gifts' then
    select username into n from profiles where id = new.to_id;
    x := concat_ws('، ', nullif(new.wood, 0) || ' خشب', nullif(new.iron, 0) || ' حديد', nullif(new.grain, 0) || ' حبوب', nullif(new.horses, 0) || ' خيول');
    perform log_act(new.from_id, 'gift', 'أرسل إلى ' || coalesce(n, '—') || ': ' || x);
  elsif TG_TABLE_NAME = 'castles' then
    if new.holder_id is not distinct from old.holder_id and new.owner_family is not distinct from old.owner_family then return new; end if;
    select name_ar into f from families where code = new.owner_family;
    if new.holder_id is not null then
      perform log_act(new.holder_id, 'castle', 'صار سيد ' || new.name_ar || ' (' || coalesce(f, '—') || ')');
    elsif old.holder_id is not null then
      perform log_act(old.holder_id, 'castle', 'لم يعد سيد ' || new.name_ar);
    end if;
  elsif TG_TABLE_NAME = 'royal_decrees' then
    perform log_act(new.king_id, 'decree', 'أصدر مرسوماً ملكياً');
  end if;
  return new;
end $$;

drop trigger if exists log_profiles on profiles;
create trigger log_profiles after insert on profiles for each row execute function trg_log();
drop trigger if exists log_articles on articles;
create trigger log_articles after insert on articles for each row execute function trg_log();
drop trigger if exists log_battles on battles;
create trigger log_battles after insert on battles for each row execute function trg_log();
drop trigger if exists log_spies on spy_missions;
create trigger log_spies after insert on spy_missions for each row execute function trg_log();
drop trigger if exists log_gifts on resource_gifts;
create trigger log_gifts after insert on resource_gifts for each row execute function trg_log();
drop trigger if exists log_castles on castles;
create trigger log_castles after update on castles for each row execute function trg_log();
drop trigger if exists log_decrees on royal_decrees;
create trigger log_decrees after insert on royal_decrees for each row execute function trg_log();

create or replace function admin_activity(p_kind text, p_q text, p_before bigint) returns setof activity_log
language plpgsql stable security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  return query select * from activity_log
    where (p_kind is null or p_kind = '' or kind = p_kind)
      and (p_q is null or p_q = '' or user_name ilike '%' || p_q || '%' or body ilike '%' || p_q || '%')
      and (p_before is null or id < p_before)
    order by id desc limit 100;
end $$;

-- 3) تعديل لاعب بالكامل
create or replace function admin_player_extra(p_id uuid) returns json
language plpgsql stable security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  return (select json_build_object('first_name', p.first_name, 'gender', p.gender, 'family_code', p.family_code,
    'treasury', p.treasury_stars, 'influence', p.influence,
    'res', (select json_build_object('wood', coalesce(r.wood,0), 'iron', coalesce(r.iron,0), 'grain', coalesce(r.grain,0), 'horses', coalesce(r.horses,0))
            from (select 1) z left join player_resources r on r.user_id = p.id),
    'castle', (select id from castles where holder_id = p.id limit 1))
    from profiles p where p.id = p_id);
end $$;

create or replace function admin_edit_player(p_id uuid, p jsonb) returns text
language plpgsql security definer set search_path = public as $$
declare t profiles; fam families; fn text; uname text; mx int; c castles; ch text[] := '{}'; k text;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  select * into t from profiles where id = p_id for update;
  if not found or t.is_admin then raise exception 'اللاعب غير موجود'; end if;

  -- الاسم والجنس والعائلة
  fn := coalesce(nullif(trim(p->>'first_name'), ''), t.first_name);
  if fn !~ '^[ء-يa-zA-Z]{2,15}$' then raise exception 'الاسم الأول كلمة واحدة من 2 إلى 15 حرفاً'; end if;
  select * into fam from families where code = coalesce(nullif(p->>'family_code', ''), t.family_code);
  if not found then raise exception 'العائلة غير موجودة'; end if;
  if p ? 'gender' and p->>'gender' in ('m', 'f') and p->>'gender' <> coalesce(t.gender, '') then
    update profiles set gender = p->>'gender' where id = p_id; ch := ch || 'الجنس'::text;
  end if;
  if fn is distinct from t.first_name or fam.code is distinct from t.family_code then
    uname := full_player_name(fn, fam.name_ar);
    if exists (select 1 from profiles where lower(username) = lower(uname) and id <> p_id) then raise exception 'الاسم «%» مستخدم', uname; end if;
    if fam.code is distinct from t.family_code then
      update castles set holder_id = null where holder_id = p_id;
      select coalesce(max(member_no), 0) into mx from profiles where family_code = fam.code;
      update profiles set family_code = fam.code, member_no = mx + 1, login_code = fam.code || '_' || (mx + 1) where id = p_id;
      ch := ch || ('العائلة: ' || fam.name_ar);
    end if;
    update profiles set first_name = fn, username = uname where id = p_id;
    ch := ch || ('الاسم: ' || uname);
  end if;

  -- الخزينة والنفوذ (قيم نهائية)
  if p ? 'treasury' and (p->>'treasury')::bigint <> t.treasury_stars then
    update profiles set treasury_stars = greatest(0, (p->>'treasury')::bigint) where id = p_id; ch := ch || ('الخزينة: ' || (p->>'treasury') || ' نجمة');
  end if;
  if p ? 'influence' and (p->>'influence')::bigint <> t.influence then
    update profiles set influence = greatest(0, (p->>'influence')::bigint) where id = p_id; ch := ch || ('النفوذ: ' || (p->>'influence'));
  end if;

  -- الجيش
  if p ? 'army' then
    for k in select jsonb_object_keys(p->'army') loop
      if exists (select 1 from units where code = k) then
        insert into armies (user_id, unit, quantity) values (p_id, k, greatest(0, (p->'army'->>k)::int))
        on conflict (user_id, unit) do update set quantity = excluded.quantity;
      end if;
    end loop;
    ch := ch || 'الجيش'::text;
  end if;

  -- الموارد
  if p ? 'res' then
    insert into player_resources (user_id) values (p_id) on conflict (user_id) do nothing;
    update player_resources set wood = greatest(0, coalesce((p->'res'->>'wood')::int, wood)), iron = greatest(0, coalesce((p->'res'->>'iron')::int, iron)),
      grain = greatest(0, coalesce((p->'res'->>'grain')::int, grain)), horses = greatest(0, coalesce((p->'res'->>'horses')::int, horses)) where user_id = p_id;
    ch := ch || 'الموارد'::text;
  end if;

  -- القلعة: 0 = بلا قلعة
  if p ? 'castle' then
    if coalesce((p->>'castle')::int, 0) = 0 then
      if exists (select 1 from castles where holder_id = p_id) then update castles set holder_id = null where holder_id = p_id; ch := ch || 'سُحبت قلعته'::text; end if;
    elsif not exists (select 1 from castles where id = (p->>'castle')::int and holder_id = p_id) then
      select * into c from castles where id = (p->>'castle')::int for update;
      if not found then raise exception 'القلعة غير موجودة'; end if;
      update castles set holder_id = null where holder_id = p_id;
      select family_code into k from profiles where id = p_id;
      update castles set holder_id = p_id, owner_family = k, captured_at = now() where id = c.id;
      ch := ch || ('القلعة: ' || c.name_ar);
    end if;
  end if;

  select username into uname from profiles where id = p_id;
  if array_length(ch, 1) > 0 then
    insert into activity_log (user_id, user_name, kind, body) values (p_id, uname, 'admin', 'عدّل المايستر الأكبر: ' || array_to_string(ch, '، '));
  end if;
  return 'تم الحفظ';
end $$;

-- تسجيل الشراء
create or replace function trg_log_buy() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  return new;
end $$;

CREATE OR REPLACE FUNCTION public.gift_caps()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER SET search_path TO 'public'
AS $function$ select jsonb_build_object('wood', gs('gift_wood'), 'iron', gs('gift_iron'), 'grain', gs('gift_grain'), 'horses', gs('gift_horses')) $function$;

CREATE OR REPLACE FUNCTION public.castle_income()
 RETURNS bigint
 LANGUAGE sql
 STABLE SECURITY DEFINER SET search_path TO 'public'
AS $function$ select gs('castle_income')::bigint $function$;

CREATE OR REPLACE FUNCTION public.claim_daily()
 RETURNS json
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare me profiles; streak int; reward bigint; members int; castles_n int; share bigint := 0;
        rw int; ri int; rg int; rh int;
begin
  select * into me from profiles where id = auth.uid() for update;
  if not found or me.is_admin then return json_build_object('ok', false); end if;
  if me.last_login_bonus is not null and me.last_login_bonus > now() - interval '24 hours' then
    return json_build_object('ok', false, 'next', me.last_login_bonus + interval '24 hours', 'streak', me.login_streak);
  end if;
  if me.last_login_bonus is null or me.last_login_bonus < now() - interval '48 hours' or me.login_streak >= 7 then
    streak := 1;
  else
    streak := me.login_streak + 1;
  end if;
  reward := case when streak = 7 then gs('daily_reward_7') else gs('daily_reward') end;
  if streak = 7 then rw := 5; ri := 3; rg := 5; rh := 1; else rw := 2; ri := 1; rg := 2; rh := 0; end if;
  if winter_active() then reward := reward / 2; rw := rw / 2; ri := ri / 2; rg := rg / 2; rh := 0; end if;
  select count(*) into castles_n from castles where owner_family = me.family_code;
  if castles_n > 0 then
    select count(*) into members from profiles where family_code = me.family_code;
    share := floor(castles_n * castle_income() / greatest(members, 1));
  end if;
  update profiles set treasury_stars = treasury_stars + reward + share, login_streak = streak, last_login_bonus = now() where id = me.id;
  perform add_resources(me.id, rw, ri, rg, rh);
  return json_build_object('ok', true, 'reward', reward, 'streak', streak, 'castle_share', share, 'castles', castles_n,
                           'res', json_build_object('wood', rw, 'iron', ri, 'grain', rg, 'horses', rh), 'winter', winter_active());
end $function$;

CREATE OR REPLACE FUNCTION public.articles_before_insert()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare words text[]; n int; uniq int; r bigint := 0; inf bigint := 0; today_count int; t weekly_topics;
begin
  perform assert_open();
  if (select count(*) from articles where author_id = auth.uid() and created_at > now() - interval '1 day') >= gs('articles_per_day') then
    raise exception 'وصلت إلى الحد اليومي: % مقالات في اليوم', gs('articles_per_day')::int;
  end if;
  new.author_id := auth.uid();
  new.title := trim(new.title);
  new.body := trim(new.body);
  if char_length(new.title) < 3 or char_length(new.title) > 120 then raise exception 'العنوان من 3 إلى 120 حرفاً'; end if;
  if char_length(new.body) > 40000 then raise exception 'المقال طويل جداً'; end if;

  -- موضوع الأسبوع: يُقبل فقط إذا كان هو الموضوع الحالي
  if new.topic_id is not null then
    t := current_topic();
    if t.id is null or t.id <> new.topic_id then new.topic_id := null; end if;
  end if;

  words := regexp_split_to_array(lower(new.body), '\s+');
  n := coalesce(array_length(words, 1), 0);
  select count(distinct w) into uniq from unnest(words) w;
  select count(*) into today_count from articles
   where author_id = auth.uid() and reward_stars > 0 and created_at > now() - interval '1 day';

  if n >= gs('min_words') and uniq >= n * 0.4 and today_count < gs('articles_rewarded_per_day') then
    if new.topic_id is not null then r := gs('topic_reward'); inf := gs('topic_influence'); else r := gs('article_reward'); inf := gs('article_influence'); end if;
  end if;

  new.word_count := n;
  new.status := 'approved';
  new.reward_stars := r;
  new.influence_total := inf;
  new.like_reward_stars := 0;
  new.rewarded_likes := 0;
  new.rewarded_views := 0;
  new.view_count := 0;
  new.best_award := false;
  new.created_at := now();
  new.approved_at := now();
  return new;
end $function$;

CREATE OR REPLACE FUNCTION public.likes_after_insert()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare a articles; reader profiles; author profiles; recent int; cnt int;
begin
  select * into a from articles where id = new.article_id for update;
  if a.status <> 'approved' then return new; end if;
  select * into reader from profiles where id = new.user_id;
  select * into author from profiles where id = a.author_id;
  if reader.family_code is not distinct from author.family_code then return new; end if;
  if a.rewarded_likes >= gs('max_rewarded_likes') then return new; end if;
  select count(*) into recent from likes l join articles x on x.id = l.article_id
   where l.user_id = new.user_id and x.author_id = a.author_id and l.rewarded
     and l.created_at > now() - interval '7 days';
  if recent >= 3 then return new; end if;

  update likes set rewarded = true where article_id = new.article_id and user_id = new.user_id;
  update articles set rewarded_likes = rewarded_likes + 1, like_reward_stars = like_reward_stars + gs('like_reward'),
                      influence_total = influence_total + gs('like_influence') where id = a.id;
  update profiles set treasury_stars = treasury_stars + gs('like_reward'), influence = influence + gs('like_influence') where id = a.author_id;

  insert into player_resources (user_id) values (a.author_id) on conflict (user_id) do nothing;
  update player_resources set like_counter = like_counter + 1 where user_id = a.author_id returning like_counter into cnt;
  if cnt % 5 = 0 then perform add_resources(a.author_id, 0, 1, 1, 0); end if;
  return new;
end $function$;

CREATE OR REPLACE FUNCTION public.finish_view(p_article bigint)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v article_views; a articles; reader profiles; author profiles;
begin
  if auth.uid() is null then return; end if;
  select * into v from article_views where article_id = p_article and user_id = auth.uid() for update;
  if not found or v.completed or v.started_at > now() - interval '30 seconds' then return; end if;
  select * into a from articles where id = p_article for update;
  if not found or a.status <> 'approved' or a.author_id = auth.uid() then return; end if;
  update article_views set completed = true where article_id = p_article and user_id = auth.uid();
  update articles set view_count = view_count + 1 where id = p_article;

  select * into reader from profiles where id = auth.uid();
  select * into author from profiles where id = a.author_id;
  if reader.is_admin or reader.family_code is not distinct from author.family_code or a.rewarded_views >= gs('max_rewarded_reads') then return; end if;
  update article_views set rewarded = true where article_id = p_article and user_id = auth.uid();
  update articles set rewarded_views = rewarded_views + 1, like_reward_stars = like_reward_stars + gs('read_reward'),
                      influence_total = influence_total + 1 where id = p_article;
  update profiles set treasury_stars = treasury_stars + gs('read_reward'), influence = influence + 1 where id = a.author_id;
end $function$;

CREATE OR REPLACE FUNCTION public.attack_player(p_target uuid)
 RETURNS json
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare me profiles; tgt profiles; a bigint; d bigint; ar numeric; dr numeric; ratio numeric;
        won boolean; loot bigint := 0; al jsonb; dl jsonb; cost bigint := gs('attack_cost'); bid bigint;
        tr player_resources; lw int := 0; li int := 0; lg int := 0; lh int := 0; lres jsonb;
begin
  perform assert_open(true);
  select * into me from profiles where id = auth.uid() for update;
  if not found or me.is_admin then raise exception 'غير مسموح'; end if;
  select * into tgt from profiles where id = p_target for update;
  if not found or tgt.is_admin then raise exception 'لا يمكن مهاجمة هذا الهدف'; end if;
  if tgt.id = me.id then raise exception 'لا يمكنك مهاجمة نفسك'; end if;
  if tgt.family_code = me.family_code then raise exception 'لا يمكنك مهاجمة أحد أفراد عائلتك'; end if;
  if tgt.created_at > now() - make_interval(days => gs('protect_days')::int) then raise exception 'هذا اللاعب جديد ومحمي لمدة % أيام', gs('protect_days')::int; end if;
  if (select count(*) from battles where attacker_id = me.id and created_at > now() - interval '1 day') >= gs('attacks_per_day') then
    raise exception 'وصلت إلى الحد اليومي: % هجمات في اليوم', gs('attacks_per_day')::int;
  end if;
  if exists (select 1 from battles where attacker_id = me.id and defender_id = tgt.id and created_at > now() - interval '1 day') then
    raise exception 'هاجمت هذا اللاعب خلال آخر 24 ساعة';
  end if;
  if me.treasury_stars < cost then raise exception 'تحريك الجيش يكلف % نجمة، وخزينتك لا تكفي', cost; end if;

  select (army_power(me.id)).atk into a;
  select (army_power(tgt.id)).def into d;
  if a = 0 then raise exception 'ليس لديك جيش'; end if;

  update profiles set treasury_stars = treasury_stars - cost where id = me.id;

  ar := a * (0.85 + random() * 0.30);
  dr := d * (0.85 + random() * 0.30);
  won := ar > dr;
  ratio := least(ar, dr) / greatest(ar, dr, 1);

  if won then
    loot := floor(tgt.treasury_stars * gs('loot_pct') / 100);
    update profiles set treasury_stars = treasury_stars - loot where id = tgt.id;
    update profiles set treasury_stars = treasury_stars + loot where id = me.id;
    select * into tr from player_resources where user_id = tgt.id for update;
    if found then
      lw := floor(tr.wood * 0.10); li := floor(tr.iron * 0.10); lg := floor(tr.grain * 0.10); lh := floor(tr.horses * 0.10);
      if lw + li + lg + lh > 0 then
        perform add_resources(tgt.id, -lw, -li, -lg, -lh);
        perform add_resources(me.id, lw, li, lg, lh);
        lres := jsonb_build_object('wood', lw, 'iron', li, 'grain', lg, 'horses', lh);
      end if;
    end if;
    al := apply_losses(me.id, 0.15 * ratio);
    dl := apply_losses(tgt.id, 0.15 + 0.15 * ratio);
  else
    al := apply_losses(me.id, 0.15 + 0.15 * ratio);
    dl := apply_losses(tgt.id, 0.15 * ratio);
  end if;

  insert into battles (attacker_id, defender_id, attacker_name, defender_name, attacker_won,
                       attack_power, defense_power, loot_stars, attacker_losses, defender_losses, loot_res)
  values (me.id, tgt.id, me.username, tgt.username, won, round(ar), round(dr), loot, al, dl, lres)
  returning id into bid;

  return json_build_object('id', bid, 'won', won, 'loot', loot, 'loot_res', lres, 'attacker_losses', al, 'defender_losses', dl,
                           'attack', round(ar), 'defense', round(dr));
end $function$;

CREATE OR REPLACE FUNCTION public.attack_castle_core(p_castle integer)
 RETURNS json
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare me profiles; c castles; h profiles; a bigint; d bigint; ar numeric; dr numeric; ratio numeric;
        won boolean; loot bigint := 0; al jsonb; dl jsonb := '{}'::jsonb; cost bigint := gs('attack_cost');
        fam_castles int; owner_name text; defender_label text;
begin
  select * into me from profiles where id = auth.uid() for update;
  if not found or me.is_admin then raise exception 'غير مسموح'; end if;
  select * into c from castles where id = p_castle for update;
  if not found then raise exception 'القلعة غير موجودة'; end if;
  if c.owner_family = me.family_code then raise exception 'هذه القلعة لعائلتك'; end if;
  select count(*) into fam_castles from castles where owner_family = me.family_code;
  if fam_castles >= 2 then raise exception 'عائلتك تملك قلعتين، وهذا هو الحد الأقصى'; end if;
  if exists (select 1 from castles where holder_id = me.id) then raise exception 'أنت تحمي قلعة، ولا يمكنك الاستيلاء على أخرى'; end if;
  if (select count(*) from battles where attacker_id = me.id and created_at > now() - interval '1 day') >= gs('attacks_per_day') then
    raise exception 'وصلت إلى الحد اليومي: % هجمات في اليوم', gs('attacks_per_day')::int;
  end if;
  if me.treasury_stars < cost then raise exception 'تحريك الجيش يكلف % نجمة، وخزينتك لا تكفي', cost; end if;

  select (army_power(me.id)).atk into a;
  if a = 0 then raise exception 'ليس لديك جيش'; end if;
  select name_ar into owner_name from families where code = c.owner_family;

  if c.holder_id is not null then
    select * into h from profiles where id = c.holder_id for update;
    select (army_power(h.id)).def * 1.25 into d;
    defender_label := h.username;
  else
    d := castle_garrison();
    defender_label := 'حرس ' || coalesce(owner_name, c.name_ar);
  end if;

  update profiles set treasury_stars = treasury_stars - cost where id = me.id;
  ar := a * (0.85 + random() * 0.30);
  dr := d * (0.85 + random() * 0.30);
  won := ar > dr;
  ratio := least(ar, dr) / greatest(ar, dr, 1);

  if won then
    al := apply_losses(me.id, 0.15 * ratio);
    if h.id is not null then
      loot := floor(h.treasury_stars * gs('loot_pct') / 100);
      update profiles set treasury_stars = treasury_stars - loot where id = h.id;
      update profiles set treasury_stars = treasury_stars + loot where id = me.id;
      dl := apply_losses(h.id, 0.15 + 0.15 * ratio);
      perform add_influence(h.id, -1);
    end if;
    update castles set owner_family = me.family_code, holder_id = me.id, captured_at = now() where id = c.id;
    perform add_influence(me.id, 5);
    insert into news (body, kind) values (me.username || case when me.gender = 'f' then ' استولت على ' else ' استولى على ' end
      || c.name_ar || ' من ' || coalesce(owner_name, 'حاميتها'), 'castle');
  else
    al := apply_losses(me.id, 0.15 + 0.15 * ratio);
    perform add_influence(me.id, -1);
    if h.id is not null then
      dl := apply_losses(h.id, 0.15 * ratio);
      perform add_influence(h.id, 2);
    end if;
    insert into news (body, kind) values (defender_label || ' صدّ هجوم ' || me.username || ' على ' || c.name_ar, 'castle');
  end if;

  insert into battles (attacker_id, defender_id, attacker_name, defender_name, attacker_won,
                       attack_power, defense_power, loot_stars, attacker_losses, defender_losses)
  values (me.id, h.id, me.username, defender_label || ' (' || c.name_ar || ')', won, round(ar), round(dr), loot, al, dl);

  return json_build_object('won', won, 'loot', loot, 'attack', round(ar), 'defense', round(dr),
                           'attacker_losses', al, 'defender_losses', dl, 'castle', c.name_ar);
end $function$;

CREATE OR REPLACE FUNCTION public.attack_castle(p_castle integer)
 RETURNS json
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare rg text; d json;
begin
  perform assert_open(true);
  select region into rg from castles where id = p_castle;
  d := active_decree();
  if d is not null and d->>'kind' = 'truce' and d->>'region' = rg then
    raise exception 'هدنة الملك سارية على قلاع %، فلا هجوم حتى تنتهي', rg;
  end if;
  return attack_castle_core(p_castle);
end $function$;

CREATE OR REPLACE FUNCTION public.spy_castle(p_castle integer, p_count integer)
 RETURNS json
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare me profiles; c castles; h profiles; have int; watch numeric; fails int; chance numeric;
        ok boolean; d bigint; atk bigint; lo bigint; hi bigint; court text;
begin
  perform assert_open(true);
  select * into me from profiles where id = auth.uid() for update;
  if not found or me.is_admin then raise exception 'غير مسموح'; end if;
  if p_count is null or p_count < 1 or p_count > 5 then raise exception 'ترسل من جاسوس واحد إلى خمسة'; end if;
  select * into c from castles where id = p_castle;
  if not found then raise exception 'القلعة غير موجودة'; end if;
  if c.owner_family = me.family_code then raise exception 'هذه القلعة لعائلتك'; end if;
  if (select count(*) from spy_missions where spy_id = me.id and created_at > now() - interval '1 day') >= gs('spies_per_day') then
    raise exception 'وصلت إلى الحد اليومي: % مهمات تجسس في اليوم', gs('spies_per_day')::int;
  end if;
  select coalesce(quantity, 0) into have from armies where user_id = me.id and unit = 'spies' for update;
  if coalesce(have, 0) < p_count then raise exception 'لا تملك هذا العدد من الجواسيس'; end if;

  -- الحراسة: 1 للقلعة بلا سيد، و1 + حراس المراقبة لسيدها
  watch := 1;
  if c.holder_id is not null then
    select * into h from profiles where id = c.holder_id;
    watch := 1 + coalesce((select quantity from armies where user_id = h.id and unit = 'watchmen'), 0);
  end if;
  -- كل فشل اليوم على نفس القلعة يرفع الحراسة 50%
  select count(*) into fails from spy_missions
    where spy_id = me.id and castle_id = c.id and not success and created_at > now() - interval '1 day';
  watch := watch * (1 + 0.5 * fails);

  chance := p_count / (p_count + watch);
  select ph.court into court from player_honors() ph where ph.id = me.id;
  if court in ('سيد الهمسات', 'سيدة الهمسات') then chance := chance + 0.15; end if;
  chance := least(0.90, greatest(0.10, chance));
  ok := random() < chance;

  if ok then
    update armies set quantity = quantity - 1 where user_id = me.id and unit = 'spies';
    d := castle_defense(c.id);
    if h.id is not null then
      atk := (army_power(h.id)).atk;
      lo := (floor(atk * 0.8 / 10.0) * 10)::bigint;
      hi := (ceil(atk * 1.2 / 10.0) * 10)::bigint;
    end if;
  else
    update armies set quantity = quantity - p_count where user_id = me.id and unit = 'spies';
  end if;

  insert into spy_missions (spy_id, spy_family, castle_id, castle_name, holder_id, holder_name, sent, success, defense, army_low, army_high)
  values (me.id, me.family_code, c.id, c.name_ar, h.id, h.username, p_count, ok, d, lo, hi);

  return json_build_object('success', ok, 'castle', c.name_ar, 'lost', case when ok then 1 else p_count end);
end $function$;

CREATE OR REPLACE FUNCTION public.start_threat(p_region text)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare t bigint; n int;
begin
  update threat_schedule set next_at = now() + make_interval(days => gs('threat_days_min')::int) + random() * make_interval(days => (gs('threat_days_max') - gs('threat_days_min'))::int) where region = p_region;
  if exists (select 1 from threats where region = p_region and status = 'warned') then return -1; end if;
  if not exists (select 1 from castles c join profiles p on p.id = c.holder_id where c.region = p_region and not p.is_admin) then return 0; end if;
  insert into threats (region, strikes_at) values (p_region, now() + interval '24 hours') returning id into t;
  insert into threat_letters (threat_id, user_id, castle_name, region, kind)
    select t, c.holder_id, c.name_ar, c.region, 'warn'
    from castles c join profiles p on p.id = c.holder_id where c.region = p_region and not p.is_admin;
  get diagnostics n = row_count;
  return n;
end $function$;

CREATE OR REPLACE FUNCTION public.resolve_threats()
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare t threats; c record; s int; d bigint; pct int; r player_resources; l jsonb;
begin
  for t in select * from threats where status = 'warned' and strikes_at <= now() order by id for update skip locked loop
    for c in select cs.id, cs.name_ar, cs.holder_id from castles cs join profiles p on p.id = cs.holder_id
             where cs.region = t.region and not p.is_admin loop
      s := gs('threat_min')::int + floor(random() * (gs('threat_max') - gs('threat_min') + 1))::int;
      d := castle_defense(c.id);
      if d >= s then
        update profiles set influence = influence + gs('threat_influence') where id = c.holder_id;
        insert into threat_letters (threat_id, user_id, castle_name, region, kind, strength, defense, repelled)
          values (t.id, c.holder_id, c.name_ar, t.region, 'result', s, d, true);
      else
        pct := least(10, greatest(3, round(3 + 7 * (s - d)::numeric / s)))::int;
        select * into r from player_resources where user_id = c.holder_id for update;
        l := json_build_object('pct', pct,
          'wood', floor(coalesce(r.wood, 0) * pct / 100.0), 'iron', floor(coalesce(r.iron, 0) * pct / 100.0),
          'grain', floor(coalesce(r.grain, 0) * pct / 100.0), 'horses', floor(coalesce(r.horses, 0) * pct / 100.0))::jsonb;
        if r.user_id is not null then
          update player_resources set wood = wood - (l->>'wood')::int, iron = iron - (l->>'iron')::int,
            grain = grain - (l->>'grain')::int, horses = horses - (l->>'horses')::int where user_id = c.holder_id;
        end if;
        insert into threat_letters (threat_id, user_id, castle_name, region, kind, strength, defense, repelled, loss)
          values (t.id, c.holder_id, c.name_ar, t.region, 'result', s, d, false, l);
      end if;
    end loop;
    update threats set status = 'done', resolved_at = now() where id = t.id;
  end loop;
end $function$;

CREATE OR REPLACE FUNCTION public.do_launch_watch(p_month date, p_ends timestamp with time zone)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare n int; players int;
begin
  if exists (select 1 from watch_calls where status = 'open') then return false; end if;
  select count(*) into players from profiles where not is_admin;
  insert into watch_calls (month, ends_at, goal) values (p_month, p_ends, greatest(300, players * gs('watch_per_player')::int)) on conflict (month) do nothing;
  get diagnostics n = row_count;
  if n = 0 then return false; end if;
  insert into messages (title, body, sender) values ('نداء حرس الليل',
    'إلى سادة الممالك السبع وسيداتها،' || chr(10) || chr(10) ||
    'الشتاء قادم، والجدار يحتاج رجالاً ومؤناً قبل أن يشتد البرد. نطلب منكم أن ترسلوا إلينا من جنودكم ومواردكم خلال سبعة أيام.' || chr(10) || chr(10) ||
    'فإن بلغت عطاياكم ما يحتاجه الجدار، صمد في وجه الشتاء، وكافأنا كل من أعان. وإن لم تبلغ، عبر الهمج جنوباً، ونال البرد من الممالك السبع جميعاً.' || chr(10) || chr(10) ||
    'القائد الأعلى لحرس الليل', 'watch');
  insert into news (body, kind) values ('نداء من الجدار: حرس الليل يطلب الرجال والمؤن قبل الشتاء', 'maester');
  return true;
end $function$;

CREATE OR REPLACE FUNCTION public.send_to_maester(p_body text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare m uuid := maester_id();
begin
  if auth.uid() is null or is_admin() then raise exception 'غير مسموح'; end if;
  if m is null then raise exception 'المايستر الأكبر غير موجود'; end if;
  p_body := trim(p_body);
  if char_length(p_body) < 2 or char_length(p_body) > 2000 then raise exception 'الرسالة من 2 إلى 2000 حرف'; end if;
  if (select count(*) from direct_messages where from_id = auth.uid() and to_id = m and created_at > now() - interval '1 day') >= gs('maester_mail_per_day') then
    raise exception 'أرسلت إلى المايستر الأكبر % رسائل اليوم، انتظر إلى الغد', gs('maester_mail_per_day')::int;
  end if;
  insert into direct_messages (from_id, to_id, body) values (auth.uid(), m, p_body);
end $function$;

CREATE OR REPLACE FUNCTION public.buy_units(p_unit text, p_qty integer)
 RETURNS bigint
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare u units; cost bigint; have int; bal bigint; pct int; nw int; ni int; ng int; nh int;
begin
  if auth.uid() is null or is_admin() then raise exception 'غير مسموح'; end if;
  perform assert_open();
  if p_qty is null or p_qty < 1 or p_qty > 100000 then raise exception 'كمية غير صحيحة'; end if;
  select * into u from units where code = p_unit;
  if not found then raise exception 'وحدة غير موجودة'; end if;
  select coalesce(quantity, 0) into have from armies where user_id = auth.uid() and unit = p_unit;
  have := coalesce(have, 0);
  if u.max_per_player is not null and have + p_qty > u.max_per_player then
    raise exception 'لا يمكنك امتلاك أكثر من % من هذه الوحدة', u.max_per_player;
  end if;
  select percent into pct from active_sale();
  cost := ceil(u.price_stars * p_qty * (100 - coalesce(pct, 0)) / 100.0);
  if winter_active() then cost := ceil(cost * 1.10); end if;
  select treasury_stars into bal from profiles where id = auth.uid() for update;
  if bal < cost then raise exception 'لا تملك ما يكفي في خزينتك'; end if;
  nw := ceil(u.need_wood * p_qty); ni := ceil(u.need_iron * p_qty);
  ng := ceil(u.need_grain * p_qty); nh := ceil(u.need_horses * p_qty);
  if nw + ni + ng + nh > 0 then
    perform add_resources(auth.uid(), -nw, -ni, -ng, -nh);
  end if;
  update profiles set treasury_stars = treasury_stars - cost where id = auth.uid();
  insert into armies (user_id, unit, quantity) values (auth.uid(), p_unit, p_qty)
  on conflict (user_id, unit) do update set quantity = armies.quantity + p_qty;
  perform log_act(auth.uid(), 'buy', 'اشترى ' || p_qty || ' من ' || u.name_ar || ' بـ ' || cost || ' نجمة');
  return bal - cost;
end $function$;

CREATE OR REPLACE FUNCTION public.send_resources(p_to uuid, p_wood integer, p_iron integer, p_grain integer, p_horses integer)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare me profiles; caps jsonb := gift_caps(); s jsonb; g jsonb; r player_resources; k text; q int; parts text[] := '{}';
  names jsonb := '{"wood":"الخشب","iron":"الحديد","grain":"الحبوب","horses":"الخيول"}';
  amt jsonb := jsonb_build_object('wood', greatest(coalesce(p_wood,0),0), 'iron', greatest(coalesce(p_iron,0),0),
                                  'grain', greatest(coalesce(p_grain,0),0), 'horses', greatest(coalesce(p_horses,0),0));
begin
  perform assert_open();
  select * into me from profiles where id = auth.uid();
  if not found or me.is_admin then raise exception 'غير مسموح'; end if;
  if me.banned then raise exception 'حسابك موقوف'; end if;
  if p_to = auth.uid() then raise exception 'لا يمكنك الإرسال لنفسك'; end if;
  if not exists (select 1 from profiles where id = p_to and not is_admin and not banned) then raise exception 'اللاعب غير موجود'; end if;
  if contact_state(auth.uid(), p_to) <> 'open' then raise exception 'ترسل الموارد فقط لمن بينك وبينه محادثة مقبولة'; end if;
  if (amt->>'wood')::int + (amt->>'iron')::int + (amt->>'grain')::int + (amt->>'horses')::int = 0 then raise exception 'اختر كمية لإرسالها'; end if;
  perform pg_advisory_xact_lock(hashtext('gift:' || auth.uid()::text));
  perform pg_advisory_xact_lock(hashtext('giftto:' || p_to::text));
  s := gift_used(auth.uid(), true); g := gift_used(p_to, false);
  select * into r from player_resources where user_id = auth.uid() for update;
  foreach k in array array['wood','iron','grain','horses'] loop
    q := (amt->>k)::int;
    if q = 0 then continue; end if;
    if q > coalesce((to_jsonb(r)->>k)::int, 0) then raise exception 'لا تملك ما يكفي من %', names->>k; end if;
    if (s->>k)::int + q > (caps->>k)::int then raise exception 'تجاوزت حدك اليومي من % (% في اليوم)', names->>k, caps->>k; end if;
    if (g->>k)::int + q > (caps->>k)::int then raise exception 'هذا اللاعب بلغ حد ما يستقبله اليوم من %', names->>k; end if;
    parts := parts || (q::text || ' ' || (names->>k));
  end loop;
  update player_resources set wood = wood - (amt->>'wood')::int, iron = iron - (amt->>'iron')::int,
    grain = grain - (amt->>'grain')::int, horses = horses - (amt->>'horses')::int where user_id = auth.uid();
  perform add_resources(p_to, (amt->>'wood')::int, (amt->>'iron')::int, (amt->>'grain')::int, (amt->>'horses')::int);
  insert into resource_gifts (from_id, to_id, wood, iron, grain, horses)
    values (auth.uid(), p_to, (amt->>'wood')::int, (amt->>'iron')::int, (amt->>'grain')::int, (amt->>'horses')::int);
  insert into direct_messages (from_id, to_id, body) values (auth.uid(), p_to, '§gift:' || amt::text);
end $function$;

CREATE OR REPLACE FUNCTION public.handle_new_user()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare fn text; fc text; gd text; fam families; n int; mx int; uname text;
begin
  -- حساب المايستر الأكبر: بلا عائلة، ويُنشأ مرة واحدة فقط بالمفتاح السري
  if new.raw_user_meta_data ? 'setup_key' then
    if exists (select 1 from profiles where is_admin) then raise exception 'maester exists'; end if;
    if encode(sha256(convert_to(coalesce(new.raw_user_meta_data->>'setup_key',''), 'UTF8')), 'hex')
       <> 'd7c8266e7cd4d3606e41c6455e5327fb648842116e267389ee609193c11ee1d3' then
      raise exception 'invalid setup key';
    end if;
    insert into profiles (id, username, login_code, is_admin) values (new.id, 'المايستر الأكبر', 'grand_maester', true);
    return new;
  end if;

  if gs('signups_open') = 0 or gs('maintenance') = 1 then raise exception 'signups closed'; end if;
  fn := trim(new.raw_user_meta_data->>'first_name');
  fc := new.raw_user_meta_data->>'family_code';
  gd := new.raw_user_meta_data->>'gender';
  if gd is null or gd not in ('m','f') then raise exception 'gender required'; end if;
  if fn is null or fn !~ '^[ء-يa-zA-Z]{2,15}$' then raise exception 'invalid first name'; end if;
  select * into fam from families where code = fc for update;
  if not found then raise exception 'family not found'; end if;
  select count(*), coalesce(max(member_no), 0) into n, mx from profiles where family_code = fc;
  if n >= 30 then raise exception 'family full'; end if;
  uname := full_player_name(fn, fam.name_ar);
  if exists (select 1 from profiles where lower(username) = lower(uname)) then raise exception 'name taken'; end if;

  insert into profiles (id, username, first_name, family_code, member_no, login_code, is_admin, gender, treasury_stars)
  values (new.id, uname, fn, fc, mx + 1, fc || '_' || (mx + 1), false, gd, gs('start_treasury')::bigint);
  if gs('start_peasants') > 0 then insert into armies (user_id, unit, quantity) values (new.id, 'peasants', gs('start_peasants')::int); end if;
  if gst('welcome_msg') <> '' and maester_id() is not null then
    insert into direct_messages (from_id, to_id, body) values (maester_id(), new.id, gst('welcome_msg'));
  end if;
  return new;
end $function$;


drop function if exists trg_log_buy();
revoke all on function gs(text), gst(text), log_act(uuid, text, text), trg_log() from public, anon, authenticated;
grant execute on function site_status() to anon, authenticated;
grant execute on function admin_settings(), admin_set_setting(text, numeric, text), admin_set_unit(text, bigint, bigint, bigint, int),
  admin_activity(text, text, bigint), admin_player_extra(uuid), admin_edit_player(uuid, jsonb) to authenticated;
select 'تم' as "التحكم الشامل";
