-- مراسيم الملك الجديدة: مرسومان في الأسبوع دون المجلس الصغير، وأحد عشر نوعاً من المراسيم
-- 1) الإعدادات (قسم الملك)
insert into game_settings (key, value, label, grp, sort, min_v, max_v) values
  ('decree_per_week', 2, 'عدد مراسيم الملك في الأسبوع', 'king', 1, 0, 14),
  ('decree_gift_max', 10, 'أقصى عطية الملك لكل لاعب (أيائل)، تُدفع من خزينة التاج', 'king', 4, 1, 70),
  ('decree_topic_reward', 49, 'موضوع الملك: زيادة نجوم المقال', 'king', 5, 0, 10000),
  ('decree_topic_influence', 5, 'موضوع الملك: زيادة نفوذ المقال', 'king', 6, 0, 1000),
  ('decree_honor_gift', 49, 'تكريم كاتب: هدية الكاتب (نجوم)', 'king', 7, 0, 10000),
  ('decree_market_pct', 50, 'يوم السوق: زيادة سعر البيع للتاج (%)', 'king', 8, 0, 300),
  ('decree_muster_pct', 25, 'التعبئة: تخفيض سعر الجنود (%)', 'king', 9, 0, 90),
  ('decree_feast_gift', 14, 'وليمة الملك: هدية كل حاضر (نجوم)', 'king', 10, 0, 10000)
on conflict (key) do nothing;
update game_settings set grp = 'king', sort = 4 where key = 'decree_gift_max';

-- 2) الجدول
alter table royal_decrees drop constraint if exists royal_decrees_kind_check;
alter table royal_decrees add constraint royal_decrees_kind_check
  check (kind in ('speech','truce','gift','topic','honor','market','amnesty','support','quiet','muster','feast'));
alter table royal_decrees add column if not exists target uuid;
alter table royal_decrees add column if not exists article_id bigint;
alter table royal_decrees add column if not exists season_id bigint;
alter table royal_decrees add column if not exists result text;
create table if not exists feast_guests (decree_id bigint references royal_decrees(id) on delete cascade, user_id uuid references profiles(id) on delete cascade,
  stars bigint not null default 0, at timestamptz not null default now(), primary key (decree_id, user_id));
alter table feast_guests enable row level security;
revoke all on feast_guests from anon, authenticated;
-- المراسيم المعلّقة عند المجلس تنفذ فوراً
update royal_decrees set council_size = 0, votes_until = now() where status = 'pending';

-- 3) أدوات
create or replace function decree_label(p_kind text) returns text language sql immutable as $$
  select case p_kind when 'speech' then 'خطاب ملكي' when 'gift' then 'عطية الملك' when 'truce' then 'سلام الملك' when 'topic' then 'موضوع الملك'
    when 'honor' then 'تكريم كاتب' when 'market' then 'يوم السوق' when 'amnesty' then 'عفو عام' when 'support' then 'نصرة مملكة'
    when 'quiet' then 'يوم الهدوء' when 'muster' then 'التعبئة' when 'feast' then 'وليمة الملك' else p_kind end $$;

create or replace function decree_on(p_kind text) returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from royal_decrees where kind = p_kind and status = 'active' and now() between starts_at and ends_at) $$;

create or replace function active_decree() returns json language sql stable security definer set search_path = public as $$
  select row_to_json(x) from (select id, kind, region, topic, ends_at, king_name from royal_decrees
    where status = 'active' and now() between starts_at and ends_at order by id desc limit 1) x $$;

create or replace function active_decrees() returns json language sql stable security definer set search_path = public as $$
  select coalesce(json_agg(json_build_object('id', d.id, 'kind', d.kind, 'region', d.region, 'topic', d.topic, 'ends_at', d.ends_at, 'king_name', d.king_name,
    'target', d.target, 'pct', case d.kind when 'market' then gs('decree_market_pct') when 'muster' then gs('decree_muster_pct') end,
    'attended', case when d.kind = 'feast' then exists (select 1 from feast_guests g where g.decree_id = d.id and g.user_id = auth.uid()) end,
    'gift', case when d.kind = 'feast' then gs('decree_feast_gift') end) order by d.id), '[]'::json)
  from royal_decrees d where d.status = 'active' and now() between d.starts_at and d.ends_at $$;
grant execute on function active_decrees() to anon, authenticated;

-- سعر البيع للتاج مع يوم السوق
create or replace function sell_price(p_res text) returns numeric language sql stable security definer set search_path = public as $$
  select case when decree_on('market') then ceil(gs('sell_' || p_res) * (100 + gs('decree_market_pct')) / 100.0) else gs('sell_' || p_res) end $$;

-- سلام الملك: لا هجوم على قلاع المملكة، ولا يخرج أهلها لقتال
create or replace function peace_check(p_region text) returns void language plpgsql stable security definer set search_path = public as $$
declare d royal_decrees; myr text;
begin
  select f.region into myr from profiles p join families f on f.code = p.family_code where p.id = auth.uid();
  for d in select * from royal_decrees where kind = 'truce' and status = 'active' and now() between starts_at and ends_at loop
    if d.region = p_region then raise exception 'سلام الملك ساري على قلاع %، فلا هجوم حتى ينتهي', d.region; end if;
    if d.region = myr then raise exception 'سلام الملك ساري على %، فلا يخرج أهلها لقتال حتى ينتهي', d.region; end if;
  end loop;
end $$;

-- 4) البلاط: كم بقي للملك من مراسيم هذا الأسبوع
create or replace function my_court() returns json language plpgsql security definer set search_path = public as $$
declare k uuid; r int; used int; lim int := gs('decree_per_week')::int; nxt timestamptz;
begin
  if auth.uid() is null then return null; end if;
  perform resolve_decrees();
  k := king_id(); r := court_rank(auth.uid());
  select count(*) into used from royal_decrees where king_id = auth.uid() and status in ('active','done') and created_at > now() - interval '7 days';
  select created_at + interval '7 days' into nxt from royal_decrees where king_id = auth.uid() and status in ('active','done') and created_at > now() - interval '7 days'
    order by created_at desc offset greatest(lim - 1, 0) limit 1;
  return json_build_object(
    'king', k = auth.uid(), 'council', coalesce(r between 2 and 9, false),
    'can_decree', k = auth.uid() and used < lim, 'left', greatest(lim - used, 0), 'per_week', lim,
    'next_at', case when used < lim then now() else nxt end,
    'players', (select count(*) from profiles where not is_admin and not banned and id <> auth.uid()),
    'gift_max', gs('decree_gift_max'), 'honor_gift', gs('decree_honor_gift'), 'feast_gift', gs('decree_feast_gift'),
    'market_pct', gs('decree_market_pct'), 'muster_pct', gs('decree_muster_pct'), 'topic_reward', gs('decree_topic_reward'),
    'king_region', (select f.region from profiles p join families f on f.code = p.family_code where p.id = auth.uid()),
    'peace_used', (select coalesce(json_agg(distinct region), '[]'::json) from royal_decrees where kind = 'truce' and status in ('active','done') and created_at > now() - interval '7 days'),
    'muster_used', exists (select 1 from royal_decrees where kind = 'muster' and status in ('active','done') and created_at > now() - interval '7 days'),
    'captives', (select coalesce(sum(n), 0) from captures where status = 'held'),
    'kw', (select json_build_object('season', s.id, 'regions', (select coalesce(json_agg(region order by region), '[]'::json) from kw_kingdoms where season_id = s.id),
        'supported', (select region from royal_decrees where kind = 'support' and season_id = s.id and status in ('active','done') limit 1))
      from kw_seasons s where s.status <> 'closed' order by s.id desc limit 1),
    'treasury', (select treasury_stars from profiles where id = auth.uid()));
end $$;

-- 5) إصدار المرسوم: ينفذ فوراً
drop function if exists propose_decree(text, text, text, text, integer, text);
create or replace function propose_decree(p_kind text, p_body text, p_region text, p_family text, p_per_player_stag integer, p_topic text, p_article bigint default null)
returns bigint language plpgsql security definer set search_path = public as $$
declare me profiles; new_id bigint; b text := trim(coalesce(p_body,'')); used int; a articles; s kw_seasons; tgt uuid; sid bigint;
begin
  select * into me from profiles where id = auth.uid();
  if king_id() is distinct from auth.uid() then raise exception 'المراسيم للملك وحده'; end if;
  if p_kind not in ('speech','truce','gift','topic','honor','market','amnesty','support','quiet','muster','feast') then raise exception 'نوع المرسوم غير معروف'; end if;
  select count(*) into used from royal_decrees where king_id = me.id and status in ('active','done') and created_at > now() - interval '7 days';
  if used >= gs('decree_per_week') then raise exception 'أصدرت مراسيم هذا الأسبوع كلها، ويتاح لك مرسوم جديد بعد %', wait_txt((select created_at + interval '7 days' from royal_decrees where king_id = me.id and status in ('active','done') and created_at > now() - interval '7 days' order by created_at desc offset greatest(gs('decree_per_week')::int - 1, 0) limit 1)); end if;
  if p_kind = 'speech' and char_length(b) < 10 then raise exception 'نص الخطاب 10 أحرف على الأقل'; end if;
  if char_length(b) > 1000 then raise exception 'نص المرسوم 1000 حرف على الأكثر'; end if;
  if exists (select 1 from banned_words w where position(w.word in lower(b)) > 0) or
     exists (select 1 from banned_words w where position(w.word in lower(coalesce(p_topic,''))) > 0) then
    raise exception 'المرسوم يحتوي على ألفاظ غير لائقة';
  end if;
  if p_kind in ('topic','market','quiet','muster','feast') and decree_on(p_kind) then raise exception 'مرسوم «%» نافذ الآن، فانتظر حتى ينتهي', decree_label(p_kind); end if;
  if p_kind = 'truce' then
    if not exists (select 1 from castles where region = p_region) then raise exception 'اختر مملكة'; end if;
    if exists (select 1 from royal_decrees where kind = 'truce' and region = p_region and status in ('active','done') and created_at > now() - interval '7 days') then
      raise exception 'أُعلن سلام الملك على % هذا الأسبوع، فاختر مملكة أخرى', p_region; end if;
  end if;
  if p_kind = 'gift' then
    if coalesce(p_per_player_stag,0) < 1 or p_per_player_stag > gs('decree_gift_max') then raise exception 'العطية من 1 إلى % أيائل لكل لاعب', gs('decree_gift_max')::int; end if;
    if p_family is not null and not exists (select 1 from families where code = p_family) then raise exception 'العائلة غير موجودة'; end if;
  end if;
  if p_kind = 'topic' and char_length(trim(coalesce(p_topic,''))) not between 3 and 120 then raise exception 'عنوان الموضوع من 3 إلى 120 حرفاً'; end if;
  if p_kind = 'honor' then
    select * into a from articles where id = p_article;
    if not found or a.status <> 'approved' then raise exception 'المقال غير موجود'; end if;
    if a.author_id = me.id then raise exception 'لا يكرّم الملك مقاله'; end if;
    if exists (select 1 from royal_decrees where kind = 'honor' and target = a.author_id and status in ('active','done') and created_at > now() - interval '30 days') then
      raise exception 'كُرّم هذا الكاتب في الشهر الأخير، فاختر كاتباً آخر'; end if;
    tgt := a.author_id;
  end if;
  if p_kind = 'amnesty' and not exists (select 1 from captures where status = 'held') then raise exception 'لا أسرى في سجون الممالك الآن'; end if;
  if p_kind = 'support' then
    select * into s from kw_seasons where status <> 'closed' order by id desc limit 1;
    if not found then raise exception 'لا حرب ممالك قائمة الآن'; end if;
    if not exists (select 1 from kw_kingdoms where season_id = s.id and region = p_region) then raise exception 'هذه المملكة لم تدخل الحرب'; end if;
    if exists (select 1 from royal_decrees where kind = 'support' and season_id = s.id and status in ('active','done')) then raise exception 'أعلنت تأييدك في هذه الحرب من قبل'; end if;
    sid := s.id;
  end if;
  if p_kind = 'muster' and exists (select 1 from royal_decrees where kind = 'muster' and status in ('active','done') and created_at > now() - interval '7 days') then
    raise exception 'التعبئة مرة واحدة في الأسبوع'; end if;
  insert into royal_decrees (king_id, king_name, kind, body, region, family_code, per_player_stars, topic, council_size, votes_until, target, article_id, season_id)
    values (me.id, me.username, p_kind, b,
      case when p_kind in ('truce','support') then p_region end,
      case when p_kind = 'gift' then p_family end,
      case when p_kind = 'gift' then p_per_player_stag * 7 end,
      case when p_kind = 'topic' then trim(p_topic) end, 0, now(), tgt, case when p_kind = 'honor' then p_article end, sid)
    returning royal_decrees.id into new_id;
  perform enact_decree(new_id);
  return new_id;
end $$;
grant execute on function propose_decree(text, text, text, text, integer, text, bigint) to authenticated;

-- 6) نفاذ المرسوم وآثاره ورسائله
create or replace function enact_decree(p_id bigint) returns void language plpgsql security definer set search_path = public as $$
declare d royal_decrees; k profiles; kt text; kf text; fam text; line text; news_t text; dur interval := interval '24 hours'; n int := 0; m int := 0;
  st bigint; own record; c captures; on_ text; s kw_seasons; a articles; au profiles; mid uuid := maester_id(); half boolean := false; pv text; pr text;
begin
  select * into d from royal_decrees where id = p_id for update;
  if d.status <> 'pending' then return; end if;
  if king_id() is distinct from d.king_id then
    update royal_decrees set status = 'cancelled', note = 'فقد الملك لقبه قبل نفاذ المرسوم' where id = p_id; return;
  end if;
  select * into k from profiles where id = d.king_id;
  kt := case when k.gender = 'f' then 'الملكة ' else 'الملك ' end || k.username;
  pv := case when k.gender = 'f' then 'ت' else '' end; pr := case when k.gender = 'f' then 'ت' else 'ي' end;
  select name_ar into fam from families where code = d.family_code;

  if d.kind = 'speech' then
    line := null; news_t := 'خطاب ملكي من ' || kt;
  elsif d.kind = 'gift' then
    update profiles set treasury_stars = treasury_stars + d.per_player_stars
      where not is_admin and not banned and id <> d.king_id and (d.family_code is null or family_code = d.family_code);
    get diagnostics n = row_count;
    if mid is not null then
      insert into direct_messages (from_id, to_id, body)
        select mid, p.id, '§kdec:' || json_build_object('k', 'gift', 'king', k.username, 'kg', k.gender, 'kf', k.family_code, 'stars', d.per_player_stars,
          'text', case when k.gender = 'f' then 'أمرت ' else 'أمر ' end || kt || ' بعطية من خزينة التاج، وقد نلت منها نصيبك، وأُضيف إلى خزينتك')::text
        from profiles p where not p.is_admin and not p.banned and p.id <> d.king_id and p.id <> mid and (d.family_code is null or p.family_code = d.family_code);
    end if;
    line := 'عطية الملك: ' || tn_coins(d.per_player_stars) || ' من خزينة التاج لكل ' || coalesce('فرد من ' || fam, 'لاعب في الممالك السبع') || '.';
    news_t := 'عطية من ' || kt || ' لكل ' || coalesce('فرد من ' || fam, 'لاعب في الممالك السبع');
    update royal_decrees set result = 'عدد من نالها: ' || n where id = p_id;
  elsif d.kind = 'truce' then
    half := d.region = (select region from families where code = k.family_code);
    if half then dur := interval '12 hours'; end if;
    line := 'سلام الملك على ' || d.region || ': لا تُهاجَم قلاعها، ولا يخرج أهلها لقتال، مدة ' || case when half then 'نصف يوم.' else 'يوم كامل.' end;
    news_t := case when half then 'أعلن' || pv || ' ' || kt || ' سلام الملك على أرض ' || case when k.gender = 'f' then 'أهلها ' else 'أهله ' end || d.region || ' نصف يوم' else 'أعلن' || pv || ' ' || kt || ' سلام الملك على ' || d.region || ' يوماً كاملاً' end;
  elsif d.kind = 'topic' then
    line := 'موضوع الملك: «' || d.topic || '». من كتب فيه خلال يوم نال رضا الملك.';
    news_t := pr || 'دعو ' || kt || ' إلى الكتابة في موضوع: ' || d.topic;
  elsif d.kind = 'honor' then
    dur := interval '7 days';
    select * into a from articles where id = d.article_id;
    select * into au from profiles where id = d.target;
    st := gs('decree_honor_gift');
    if st > 0 then update profiles set treasury_stars = treasury_stars + st where id = d.target; end if;
    perform maester_letter(d.target, '§kdec:' || json_build_object('k', 'honor', 'king', k.username, 'kg', k.gender, 'kf', k.family_code, 'stars', st,
      'text', case when k.gender = 'f' then 'كرّمت ' else 'كرّم ' end || kt || ' مقالك «' || a.title || '»، فنلت لقب قلم الملك مدة أسبوع، وأُضيفت هديته إلى خزينتك')::text);
    line := 'تكريم كاتب: كرّم' || pv || ' ' || kt || ' مقال «' || a.title || '» لكاتبه ' || au.username || '، فنال لقب قلم الملك مدة أسبوع.';
    news_t := 'كرّم' || pv || ' ' || kt || ' مقال ' || au.username;
    update royal_decrees set result = 'كُرّم ' || au.username where id = p_id;
  elsif d.kind = 'market' then
    line := 'يوم السوق: يشتري التاج الموارد بأعلى من سعرها يوماً كاملاً.';
    news_t := 'أعلن' || pv || ' ' || kt || ' يوم السوق';
  elsif d.kind = 'amnesty' then
    dur := interval '0';
    for own in select distinct owner from captures where status = 'held' loop
      select username into on_ from profiles where id = own.owner;
      for c in select * from captures where owner = own.owner and status = 'held' for update loop
        update captures set status = 'freed', closed_at = now(), note = 'عفو عام' where id = c.id;
        perform cap_return(c);
        perform cap_letter(c.captor, 'freed', c, c.owner, 'أصدر' || pv || ' ' || kt || ' عفواً عاماً، فأُطلق سراح أسرى ' || on_ || ' من سجنك.');
        n := n + c.n;
      end loop;
      perform cap_letter(own.owner, 'back', c, c.captor, 'أصدر' || pv || ' ' || kt || ' عفواً عاماً، فعاد رجالك الأسرى كلهم إلى جيشك دون فدية.');
      m := m + 1;
    end loop;
    line := 'عفو عام: أُطلق سراح كل الأسرى في سجون الممالك، وعادوا إلى جيوشهم دون فدية.';
    news_t := 'أصدر' || pv || ' ' || kt || ' عفواً عاماً عن كل الأسرى';
    update royal_decrees set result = 'الأسرى المطلقون: ' || n || ' · أصحابهم: ' || m where id = p_id;
  elsif d.kind = 'support' then
    select * into s from kw_seasons where id = d.season_id;
    dur := greatest(coalesce(s.ends_at, now()) - now(), interval '1 hour');
    line := 'نصرة مملكة: يقف التاج مع ' || d.region || ' في حرب الممالك، فإن انتصرت نال كل من تبرع بجنوده فيها ضعف تكريم الملك.';
    news_t := 'أعلن' || pv || ' ' || kt || ' ' || case when k.gender = 'f' then 'تأييدها' else 'تأييده' end || ' لـ ' || d.region || ' في حرب الممالك';
  elsif d.kind = 'quiet' then
    line := 'يوم الهدوء: لا تجسس في الممالك السبع يوماً كاملاً.';
    news_t := 'أعلن' || pv || ' ' || kt || ' يوم الهدوء';
  elsif d.kind = 'muster' then
    dur := interval '12 hours';
    line := 'التعبئة: ينقص سعر الجنود في السوق ' || gs('decree_muster_pct')::int || '% مدة نصف يوم.';
    news_t := 'أعلن' || pv || ' ' || kt || ' التعبئة';
  elsif d.kind = 'feast' then
    line := 'وليمة الملك: كل من يحضر الوليمة اليوم ينال هدية من خزينة التاج.';
    news_t := 'أقام' || pv || ' ' || kt || ' وليمة الملك';
    update royal_decrees set result = 'حضرها 0' where id = p_id;
  end if;

  update royal_decrees set status = case when dur = interval '0' then 'done' else 'active' end, starts_at = now(), ends_at = now() + dur where id = p_id;
  insert into messages (title, body, sender) values ('مرسوم ملكي',
    '§decree:' || d.id || chr(10) || d.body || coalesce(chr(10) || '§order:' || line, ''), 'king');
  insert into news (body, kind) values (news_t, 'maester');
end $$;
revoke execute on function enact_decree(bigint) from public, anon, authenticated;

-- المراسيم المعلّقة لا تنتظر المجلس
create or replace function resolve_decrees() returns void language plpgsql security definer set search_path = public as $$
declare d royal_decrees;
begin
  update royal_decrees set status = 'done' where status = 'active' and ends_at <= now();
  for d in select * from royal_decrees where status = 'pending' order by id for update skip locked loop
    perform enact_decree(d.id);
  end loop;
end $$;

create or replace function vote_decree(p_id bigint, p_approve boolean) returns void language plpgsql security definer set search_path = public as $$
begin raise exception 'مراسيم الملك تنفذ دون تصويت'; end $$;

-- 7) وليمة الملك
create or replace function feast_attend() returns bigint language plpgsql security definer set search_path = public as $$
declare d royal_decrees; me profiles; g bigint := gs('decree_feast_gift'); kp profiles; n int;
begin
  select * into me from profiles where id = auth.uid();
  if not found or me.is_admin or me.banned then raise exception 'غير مسموح'; end if;
  select * into d from royal_decrees where kind = 'feast' and status = 'active' and now() between starts_at and ends_at order by id desc limit 1;
  if not found then raise exception 'لا وليمة اليوم'; end if;
  if d.king_id = me.id then raise exception 'أنت صاحب الوليمة'; end if;
  insert into feast_guests (decree_id, user_id, stars) values (d.id, me.id, g) on conflict do nothing;
  if not found then raise exception 'حضرت الوليمة من قبل'; end if;
  if g > 0 then update profiles set treasury_stars = treasury_stars + g where id = me.id; end if;
  select * into kp from profiles where id = d.king_id;
  perform maester_letter(me.id, '§kdec:' || json_build_object('k', 'feast', 'king', kp.username, 'kg', kp.gender, 'kf', kp.family_code, 'stars', g,
    'text', 'حضرت وليمة ' || case when kp.gender = 'f' then 'الملكة ' else 'الملك ' end || kp.username || '، ونلت هدية من خزينة التاج أُضيفت إلى خزينتك')::text);
  select count(*) into n from feast_guests where decree_id = d.id;
  update royal_decrees set result = 'حضرها ' || n where id = d.id;
  return g;
end $$;
grant execute on function feast_attend() to authenticated;

-- 8) نصرة مملكة: ضعف التكريم تلقائياً عند انتصارها
create or replace function kw_support_pay(p_battle bigint) returns void language plpgsql security definer set search_path = public as $$
declare b kw_battles; d royal_decrees; g bigint; r record; n int := 0; kt text; kp profiles; t text;
begin
  select * into b from kw_battles where id = p_battle;
  if b.winner is null or exists (select 1 from kw_honors where battle_id = b.id) then return; end if;
  select * into d from royal_decrees where kind = 'support' and season_id = b.season_id and region = b.winner and status in ('active','done') limit 1;
  if not found then return; end if;
  select * into kp from profiles where id = d.king_id;
  kt := case when kp.gender = 'f' then 'الملكة ' else 'الملك ' end || kp.username;
  g := gs('kw_king_gift') * 2;
  t := 'انتصر جيش ' || b.winner || ' الذي ' || case when kp.gender = 'f' then 'أيّدته ' else 'أيّده ' end || kt || '، فنال كل من تبرع بجنوده فيه ضعف تكريم الملك من خزينة التاج: ' || tn_coins(g) || '.';
  for r in select distinct user_id from kw_donations where season_id = b.season_id and region = b.winner loop
    if g > 0 then update profiles set treasury_stars = treasury_stars + g where id = r.user_id; end if;
    perform kw_letter(r.user_id, 'نصرة الملك', t, 'win');
    n := n + 1;
  end loop;
  insert into kw_honors (battle_id, king, gift, donors) values (b.id, d.king_id, g, n);
  perform kw_letter(null, 'نصرة الملك', t || ' عدد المكرّمين: ' || n || '.', 'report');
  insert into news (body, kind) values ('انتصر ' || b.winner || ' بتأييد ' || kt || '، فنال مقاتلوه ضعف التكريم', 'war');
  update royal_decrees set result = 'انتصرت، وعدد من نال ضعف التكريم: ' || n where id = d.id;
end $$;

-- 9) ربط المراسيم بالمواضع القائمة
do $$ declare src text; fn text; n int := 0;
begin
  -- سلام الملك في الهجوم والحملات
  foreach fn in array array['attack_castle(integer)', 'declare_campaign(integer)', 'declare_alliance_campaign(integer)'] loop
    if to_regprocedure(fn) is null then continue; end if;
    src := pg_get_functiondef(fn::regprocedure);
    if position('peace_check' in src) = 0 then
      src := regexp_replace(src, 'if d is not null and d->>''kind'' = ''truce'' and d->>''region'' = ([a-z_.]+) then', 'perform peace_check(\1);' || E'\n  ' || 'if false then', 'g');
      if position('peace_check' in src) = 0 then raise exception 'لم يُعثر على موضع السلام في %', fn; end if;
      execute src; n := n + 1;
    end if;
  end loop;
  -- يوم الهدوء: لا تجسس
  src := pg_get_functiondef('spy_castle(integer,integer)'::regprocedure);
  if position('decree_on(''quiet'')' in src) = 0 then
    src := regexp_replace(src, 'perform assert_open\(true\);', 'perform assert_open(true);' || E'\n  ' || 'if decree_on(''quiet'') then raise exception ''يوم الهدوء ساري بأمر الملك، فلا تجسس حتى ينتهي''; end if;');
    if position('decree_on(''quiet'')' in src) = 0 then raise exception 'لم يُعثر على موضع الهدوء'; end if;
    execute src;
  end if;
  -- يوم السوق: سعر البيع للتاج
  foreach fn in array array['estate_sell(text,integer)', 'estates_info()'] loop
    src := pg_get_functiondef(fn::regprocedure);
    if position('sell_price(' in src) = 0 then
      src := replace(src, 'gs(''sell_'' || ', 'sell_price(');
      if position('sell_price(' in src) = 0 then raise exception 'لم يُعثر على سعر البيع في %', fn; end if;
      execute src;
    end if;
  end loop;
  -- نصرة مملكة بعد حسم المعركة
  src := pg_get_functiondef('kw_resolve(bigint)'::regprocedure);
  if position('kw_support_pay' in src) = 0 then
    src := regexp_replace(src, '(resolved_at = now\(\) where id = b\.id;)', '\1' || E'\n  ' || 'perform kw_support_pay(b.id);');
    if position('kw_support_pay' in src) = 0 then raise exception 'لم يُعثر على موضع النصرة'; end if;
    execute src;
  end if;
end $$;

-- التعبئة: تخفيض الجنود يمر عبر تخفيض السوق القائم
create or replace function active_sale() returns table(percent integer, ends_at timestamptz) language sql stable security definer set search_path = public as $$
  select x.percent, x.ends_at from (
    select s.percent, s.ends_at from market_sales s where now() between s.starts_at and s.ends_at and not winter_active()
    union all
    select gs('decree_muster_pct')::int, d.ends_at from royal_decrees d where d.kind = 'muster' and d.status = 'active' and now() between d.starts_at and d.ends_at
  ) x order by x.percent desc limit 1 $$;

-- موضوع الملك: الزيادة من الإعدادات
create or replace function articles_royal_bonus() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.royal_topic then
    if not decree_on('topic') then new.royal_topic := false;
    elsif new.reward_stars > 0 then
      new.reward_stars := new.reward_stars + gs('decree_topic_reward'); new.influence_total := new.influence_total + gs('decree_topic_influence');
    end if;
  end if;
  return new;
end $$;

-- 10) المايستر يرى كل المراسيم بنتائجها
drop function if exists decrees_admin();
create or replace function decrees_admin() returns json language plpgsql stable security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  return coalesce((select json_agg(json_build_object('id', d.id, 'kind', d.kind, 'label', decree_label(d.kind), 'status', d.status, 'king_name', d.king_name,
    'body', d.body, 'region', d.region, 'topic', d.topic, 'note', d.note, 'result', d.result, 'created_at', d.created_at, 'ends_at', d.ends_at,
    'stars', d.per_player_stars, 'family', f.name_ar, 'target_name', t.username) order by d.created_at desc)
    from (select * from royal_decrees order by created_at desc limit 40) d left join families f on f.code = d.family_code left join profiles t on t.id = d.target), '[]'::json);
end $$;
grant execute on function decrees_admin() to authenticated;

select (select count(*) from game_settings where grp = 'king' and key like 'decree_%') as "إعدادات المراسيم",
  case when position('peace_check' in pg_get_functiondef('declare_campaign(integer)'::regprocedure)) > 0 then 'تم' else 'لا' end as "سلام الملك",
  case when position('quiet' in pg_get_functiondef('spy_castle(integer,integer)'::regprocedure)) > 0 then 'تم' else 'لا' end as "يوم الهدوء",
  case when position('sell_price' in pg_get_functiondef('estate_sell(text,integer)'::regprocedure)) > 0 then 'تم' else 'لا' end as "يوم السوق",
  case when position('kw_support_pay' in pg_get_functiondef('kw_resolve(bigint)'::regprocedure)) > 0 then 'تم' else 'لا' end as "نصرة مملكة";
