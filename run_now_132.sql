-- «دورة مباريات» + مناسبة أو مكان، ورسالة إلغاء لكل اللاعبين إن لم يكتمل العدد
alter table tourneys add column if not exists place text;

drop function if exists admin_tourney_save(text, timestamptz, timestamptz, bigint, bigint, boolean);
create or replace function admin_tourney_save(p_kind text, p_name text, p_starts timestamptz, p_close timestamptz, p_fee bigint, p_add bigint, p_announce boolean)
returns bigint language plpgsql security definer set search_path = public as $$
declare t tourneys; n int; nm text; pl text; isnew boolean := false; b text; wh text;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  p_name := trim(coalesce(p_name, ''));
  if char_length(p_name) < 2 or char_length(p_name) > 40 then raise exception 'اكتب ما يكمل اسم الدورة (من 2 إلى 40 حرفاً)'; end if;
  if p_kind not in ('occasion', 'place') then raise exception 'اختر مناسبة أو مكاناً'; end if;
  nm := 'دورة مباريات ' || p_name; pl := case when p_kind = 'place' then p_name end;
  if p_starts is null or p_starts < now() + interval '10 minutes' then raise exception 'اختر موعداً قادماً للدورة'; end if;
  if p_close is null or p_close > p_starts then raise exception 'يجب أن يُغلق التسجيل قبل موعد الدورة أو عنده'; end if;
  if coalesce(p_fee, 0) < 0 or coalesce(p_add, 0) < 0 then raise exception 'قيمة غير صحيحة'; end if;
  select * into t from tourneys where status = 'open' order by id desc limit 1 for update;
  if t.id is null then
    if p_close <= now() then raise exception 'اختر موعداً قادماً لإغلاق التسجيل'; end if;
    insert into tourneys (title, place, starts_at, close_at, fee, crown_add, reg_open) values (nm, pl, p_starts, p_close, coalesce(p_fee, 0), coalesce(p_add, 0), true) returning * into t;
    isnew := true;
  else
    select count(*) into n from tourney_entries where tourney_id = t.id;
    if n > 0 and coalesce(p_fee, 0) <> t.fee then raise exception 'لا تُغيَّر رسوم الدخول بعد أن سجّل فيها لاعبون'; end if;
    update tourneys set title = nm, place = pl, starts_at = p_starts, close_at = p_close, fee = coalesce(p_fee, 0), crown_add = coalesce(p_add, 0) where id = t.id returning * into t;
  end if;
  if p_announce then
    wh := case when pl is not null then 'في ' || pl else 'في ساحة كينجزلاندينج' end;
    b := 'السيدات والسادة في ممالك وستروس السبع،' || E'\n\n'
      || case when isnew then 'يُعلن قيّم المباريات عن «' || nm || '»، وتُقام ' || wh || ' ' || ar_when(t.starts_at) || '.'
              else 'تغيّر موعد «' || nm || '»، وتُقام الآن ' || wh || ' ' || ar_when(t.starts_at) || '.' end || E'\n\n'
      || 'التسجيل مفتوح حتى ' || ar_when(coalesce(t.close_at, t.starts_at)) || '، ورسوم الدخول ' || coalesce(tn_coins(t.fee), 'لا شيء') || '.'
      || ' ولا تُقام الدورة إلا إذا سجّل فيها ' || gs('tourney_min') || ' فرسان على الأقل.'
      || E'\n\n' || 'فأعدّوا فرسانكم، وسجّلوهم من صفحة البطولة.';
    insert into messages (title, body, sender) values (case when isnew then nm else 'موعد جديد: ' || nm end, b, 'tourney');
    insert into news (body, kind) values (case when isnew then 'أُعلن عن «' || nm || '»، وتُقام ' || ar_when(t.starts_at) else 'موعد «' || nm || '» صار ' || ar_when(t.starts_at) end, 'maester');
  end if;
  return t.id;
end $$;
grant execute on function admin_tourney_save(text, text, timestamptz, timestamptz, bigint, bigint, boolean) to authenticated;

-- اسم الدورة في رسائل النتائج والأخبار، ورسالة الإلغاء لكل اللاعبين
do $$ declare src text;
begin
  src := pg_get_functiondef('tourney_run'::regproc);
  src := replace(src, '''انتهت بطولة الفرسان', '''انتهت '' || coalesce(t.title, ''بطولة الفرسان'') || ''');
  src := replace(src, ''' ببطولة الفرسان''', ''' ب'' || coalesce(t.title, ''بطولة الفرسان'')');
  src := replace(src, '''لم يكتمل عدد المشاركين في بطولة الفرسان، فأُلغيت.''', '''لم يكتمل عدد الفرسان في «'' || coalesce(t.title, ''بطولة الفرسان'') || ''»، فأُلغيت.''');
  execute src;
  src := pg_get_functiondef('tn_report'::regproc);
  if position('tourney_min_msg' in src) = 0 then
    src := replace(src, 'insert into tourney_letters (user_id, tourney_id, title, body) values (null, t.id, ''أُلغيت بطولة الفرسان'', b);',
      'insert into tourney_letters (user_id, tourney_id, title, body) values (null, t.id, ''أُلغيت '' || coalesce(t.title, ''بطولة الفرسان''), b);
    -- tourney_min_msg
    insert into messages (title, body, sender) values (''أُلغيت '' || coalesce(t.title, ''بطولة الفرسان''),
      ''السيدات والسادة في ممالك وستروس السبع،'' || E''\n\n'' || ''أُلغيت «'' || coalesce(t.title, ''بطولة الفرسان'') || ''» التي كانت مقررة '' || ar_when(t.starts_at)
      || ''، لأن عدد الفرسان المسجلين لم يبلغ '' || gs(''tourney_min'') || ''. ورُدّت رسوم الدخول إلى من سجّل.'' || E''\n\n'' || ''ترقّبوا إعلان الدورة القادمة.'', ''tourney'');
    insert into news (body, kind) values (''أُلغيت «'' || coalesce(t.title, ''بطولة الفرسان'') || ''» لأن عدد الفرسان لم يكتمل'', ''maester'');');
    src := replace(src, 'values (null, t.id, ''تقرير بطولة الفرسان'', b)', 'values (null, t.id, ''تقرير '' || coalesce(t.title, ''بطولة الفرسان''), b)');
    src := replace(src, 'b := ''أُلغيت بطولة الفرسان المقررة في ''', 'b := ''أُلغيت «'' || coalesce(t.title, ''بطولة الفرسان'') || ''» المقررة في ''');
    execute src;
  end if;
  -- المكان في صفحة اللاعب ولوحة المايستر
  src := pg_get_functiondef('tourney_info'::regproc);
  src := replace(src, '''title'', coalesce(t.title, ''بطولة الفرسان''), ''starts_at''', '''title'', coalesce(t.title, ''بطولة الفرسان''), ''place'', t.place, ''starts_at''');
  execute src;
  src := pg_get_functiondef('admin_tourney'::regproc);
  src := replace(src, '''title'', coalesce(t.title, ''بطولة الفرسان''),', '''title'', coalesce(t.title, ''بطولة الفرسان''), ''place'', t.place,');
  execute src;
end $$;
select 'تم' as "دورة المباريات";
