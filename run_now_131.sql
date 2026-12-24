-- البطولة لا تُنشأ تلقائياً: المايستر يعلنها ويحدد موعدها
alter table tourneys add column if not exists title text;
alter table tourneys add column if not exists close_at timestamptz;

create or replace function tourney_current() returns tourneys language plpgsql security definer set search_path = public as $$
declare t tourneys;
begin
  select * into t from tourneys where status = 'open' order by id desc limit 1;
  return t;
end $$;

-- إزالة البطولة التي أُنشئت تلقائياً ولم يسجل فيها أحد
delete from tourneys t where t.status = 'open' and not exists (select 1 from tourney_entries e where e.tourney_id = t.id);
delete from game_settings where key in ('tourney_day', 'tourney_hour');
update game_settings set label = 'رسوم الدخول المقترحة عند إعلان بطولة (نجوم)' where key = 'tourney_fee';
update game_settings set label = 'ما تضيفه الخزينة إلى الجائزة، مقترحاً عند إعلان بطولة (نجوم)' where key = 'tourney_add';
update game_settings set label = 'إغلاق التسجيل المقترح: قبل البطولة بكم ساعة' where key = 'tourney_close_hours';

create or replace function ar_when(p timestamptz) returns text language plpgsql immutable as $$
declare l timestamp := p at time zone 'Asia/Muscat'; h int := extract(hour from l)::int; mi int := extract(minute from l)::int;
begin
  return (array['الأحد','الاثنين','الثلاثاء','الأربعاء','الخميس','الجمعة','السبت'])[extract(dow from l)::int + 1] || ' ' || extract(day from l)::int || ' '
    || (array['يناير','فبراير','مارس','أبريل','مايو','يونيو','يوليو','أغسطس','سبتمبر','أكتوبر','نوفمبر','ديسمبر'])[extract(month from l)::int]
    || '، الساعة ' || case when h % 12 = 0 then 12 else h % 12 end || case when mi > 0 then ':' || lpad(mi::text, 2, '0') else '' end
    || case when h < 12 then ' صباحاً' else ' مساءً' end || ' بتوقيت مسقط';
end $$;

create or replace function tn_coins(s bigint) returns text language sql immutable as $$
  select nullif(concat_ws(' و', case when s / 1470 > 0 then (s / 1470) || ' تنين' end, case when s % 1470 / 49 > 0 then (s % 1470 / 49) || ' قمر' end,
    case when s % 49 / 7 > 0 then (s % 49 / 7) || ' أيل' end, case when s % 7 > 0 then (s % 7) || ' نجمة' end), '') $$;

create or replace function admin_tourney_save(p_title text, p_starts timestamptz, p_close timestamptz, p_fee bigint, p_add bigint, p_announce boolean)
returns bigint language plpgsql security definer set search_path = public as $$
declare t tourneys; n int; nm text; isnew boolean := false; b text;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  nm := coalesce(nullif(trim(p_title), ''), 'بطولة الفرسان');
  if char_length(nm) > 60 then raise exception 'اسم البطولة طويل'; end if;
  if p_starts is null or p_starts < now() + interval '10 minutes' then raise exception 'اختر موعداً قادماً للبطولة'; end if;
  if p_close is null or p_close > p_starts then raise exception 'يجب أن يُغلق التسجيل قبل موعد البطولة أو عنده'; end if;
  if coalesce(p_fee, 0) < 0 or coalesce(p_add, 0) < 0 then raise exception 'قيمة غير صحيحة'; end if;
  select * into t from tourneys where status = 'open' order by id desc limit 1 for update;
  if t.id is null then
    if p_close <= now() then raise exception 'اختر موعداً قادماً لإغلاق التسجيل'; end if;
    insert into tourneys (title, starts_at, close_at, fee, crown_add, reg_open) values (nm, p_starts, p_close, coalesce(p_fee, 0), coalesce(p_add, 0), true) returning * into t;
    isnew := true;
  else
    select count(*) into n from tourney_entries where tourney_id = t.id;
    if n > 0 and coalesce(p_fee, 0) <> t.fee then raise exception 'لا تُغيَّر رسوم الدخول بعد أن سجّل فيها لاعبون'; end if;
    update tourneys set title = nm, starts_at = p_starts, close_at = p_close, fee = coalesce(p_fee, 0), crown_add = coalesce(p_add, 0) where id = t.id returning * into t;
  end if;
  if p_announce then
    b := 'السيدات والسادة في ممالك وستروس السبع،' || E'\n\n'
      || case when isnew then 'يُعلن قيّم المباريات عن «' || nm || '» في ساحة كينجزلاندينج، وتُقام ' || ar_when(t.starts_at) || '.'
              else 'تغيّر موعد «' || nm || '»، وتُقام الآن ' || ar_when(t.starts_at) || '.' end || E'\n\n'
      || 'التسجيل مفتوح حتى ' || ar_when(coalesce(t.close_at, t.starts_at)) || '، ورسوم الدخول ' || coalesce(tn_coins(t.fee), 'لا شيء') || '.'
      || E'\n\n' || 'فأعدّوا فرسانكم، وسجّلوهم من صفحة البطولة.';
    insert into messages (title, body, sender) values (case when isnew then nm else 'موعد جديد: ' || nm end, b, 'tourney');
    insert into news (body, kind) values (case when isnew then 'أُعلن عن «' || nm || '»، وتُقام ' || ar_when(t.starts_at) else 'موعد «' || nm || '» صار ' || ar_when(t.starts_at) end, 'maester');
  end if;
  return t.id;
end $$;
grant execute on function admin_tourney_save(text, timestamptz, timestamptz, bigint, bigint, boolean) to authenticated;

-- موعد إغلاق التسجيل يحدده المايستر، وما بعد ذلك كما هو
do $$ declare f text; src text;
begin
  foreach f in array array['tourney_info', 'tourney_join', 'tourney_leave', 'admin_tourney'] loop
    src := pg_get_functiondef(f::regproc);
    src := replace(src, 't.starts_at - make_interval(hours => gs(''tourney_close_hours'')::int)', 'coalesce(t.close_at, t.starts_at - make_interval(hours => gs(''tourney_close_hours'')::int))');
    if f = 'admin_tourney' and position('''dfee''' in src) = 0 then
      src := replace(src, '''cur'', case when t.id is null then null else json_build_object(''id'', t.id,',
        '''dfee'', gs(''tourney_fee''), ''dadd'', gs(''tourney_add''), ''dclose'', gs(''tourney_close_hours''), ''cur'', case when t.id is null then null else json_build_object(''id'', t.id, ''title'', coalesce(t.title, ''بطولة الفرسان''),');
      src := replace(src, '''history'', (select coalesce(json_agg(json_build_object(''id'', h.id,', '''history'', (select coalesce(json_agg(json_build_object(''id'', h.id, ''title'', coalesce(h.title, ''بطولة الفرسان''),');
    end if;
    execute src;
  end loop;
  src := pg_get_functiondef('admin_tourney_action'::regproc);
  src := replace(src, 'أُلغيت بطولة الفرسان هذا الأسبوع.', 'أُلغيت بطولة الفرسان.');
  src := replace(src, 'استُبعدت من بطولة الفرسان هذا الأسبوع،', 'استُبعدت من بطولة الفرسان،');
  execute src;
end $$;

-- صفحة اللاعب: اسم البطولة، فرسان الساحة، ومنصة البطولة الماضية
create or replace function tourney_info() returns json language plpgsql security definer set search_path = public as $$
declare me profiles; t tourneys; last tourneys; my tourney_entries; cl timestamptz;
begin
  select * into me from profiles where id = auth.uid();
  if not found then return null; end if;
  perform resolve_tourney();
  select * into t from tourneys where status = 'open' order by id desc limit 1;
  select * into last from tourneys where status = 'done' order by finished_at desc limit 1;
  if t.id is not null then
    select * into my from tourney_entries where tourney_id = t.id and user_id = me.id;
    cl := coalesce(t.close_at, t.starts_at - make_interval(hours => gs('tourney_close_hours')::int));
  end if;
  return json_build_object('on', gs('tourney_on') = 1, 'treasury', me.treasury_stars,
    'cur', case when t.id is null then null else json_build_object('id', t.id, 'title', coalesce(t.title, 'بطولة الفرسان'), 'starts_at', t.starts_at, 'close_at', cl,
      'reg', t.reg_open and now() < cl, 'fee', t.fee,
      'pot', (select coalesce(sum(paid), 0) from tourney_entries where tourney_id = t.id) + t.crown_add,
      'count', (select count(*) from tourney_entries where tourney_id = t.id), 'min', gs('tourney_min'),
      'entrants', (select coalesce(json_agg(json_build_object('id', e.user_id, 'username', p.username, 'family_code', p.family_code, 'knight', k.name, 'level', k.level) order by e.created_at), '[]'::json)
         from tourney_entries e join profiles p on p.id = e.user_id left join tknights k on k.user_id = e.user_id and e.unit = 'tknight' where e.tourney_id = t.id)) end,
    'mine', case when my.user_id is null then null else json_build_object('unit', my.unit) end,
    'units', (select json_object_agg(u.code, coalesce(a.quantity, 0)) from units u left join armies a on a.user_id = me.id and a.unit = u.code where u.code in ('light_cavalry', 'knights', 'kingsguard')),
    'last', case when last.id is null then null else json_build_object('id', last.id, 'title', coalesce(last.title, 'بطولة الفرسان'), 'at', last.finished_at, 'pot', last.pot, 'champion', last.champion,
      'cn', (select username from profiles where id = last.champion), 'bracket', tourney_bracket(last.id, false),
      'podium', (select coalesce(json_agg(json_build_object('place', e.place, 'id', e.user_id, 'username', p.username, 'family_code', p.family_code, 'knight', k.name, 'level', k.level, 'prize', e.prize) order by e.place, p.username), '[]'::json)
         from tourney_entries e join profiles p on p.id = e.user_id left join tknights k on k.user_id = e.user_id and e.unit = 'tknight' where e.tourney_id = last.id and e.place is not null),
      'me', (select json_build_object('place', place, 'out', out_round, 'prize', prize) from tourney_entries where tourney_id = last.id and user_id = me.id)) end);
end $$;
select 'تم' as "إعلان البطولة";
