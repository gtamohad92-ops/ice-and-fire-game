-- رسائل التتويج: إعلان ملكي لكل الممالك، ورسالة للملك الجديد، ورسالة للملك السابق (شغّل run_now_223 قبله)
create or replace function ar_ord(n int, f boolean default false) returns text language plpgsql immutable as $$
declare um text[] := array['الأول','الثاني','الثالث','الرابع','الخامس','السادس','السابع','الثامن','التاسع'];
        uf text[] := array['الأولى','الثانية','الثالثة','الرابعة','الخامسة','السادسة','السابعة','الثامنة','التاسعة'];
        tn text[] := array['','العشرون','الثلاثون','الأربعون','الخمسون','الستون','السبعون','الثمانون','التسعون'];
        u text[]; one text; t int; r int;
begin
  u := case when f then uf else um end; one := case when f then 'الحادية' else 'الحادي' end;
  if n < 1 then return n::text; end if;
  if n < 10 then return u[n]; end if;
  if n = 10 then return case when f then 'العاشرة' else 'العاشر' end; end if;
  if n < 20 then return case when n = 11 then one else u[n - 10] end || case when f then ' عشرة' else ' عشر' end; end if;
  if n < 100 then t := n / 10; r := n % 10;
    return case when r = 0 then tn[t] else case when r = 1 then one else u[r] end || ' و' || tn[t] end; end if;
  return n::text;
end $$;

create or replace function ar_dur(secs bigint) returns text language plpgsql immutable as $$
declare d int := secs / 86400; h int := (secs % 86400) / 3600; m int := (secs % 3600) / 60;
  ds text := ar_count(d, 'يوماً واحداً', 'يومين', 'أيام', 'يوماً');
  hs text := ar_count(h, 'ساعة واحدة', 'ساعتين', 'ساعات', 'ساعة');
  ms text := ar_count(m, 'دقيقة واحدة', 'دقيقتين', 'دقائق', 'دقيقة');
begin
  if d > 0 then return ds || case when h > 0 then ' و' || hs else '' end; end if;
  if h > 0 then return hs || case when m > 0 then ' و' || ms else '' end; end if;
  if m > 0 then return ms; end if;
  return 'أقل من دقيقة';
end $$;

create or replace function ar_day(t timestamptz) returns text language sql immutable as $$
  select (array['الأحد','الاثنين','الثلاثاء','الأربعاء','الخميس','الجمعة','السبت'])[extract(dow from t at time zone 'Asia/Muscat')::int + 1] || ' '
    || extract(day from t at time zone 'Asia/Muscat')::int || ' '
    || (array['يناير','فبراير','مارس','أبريل','مايو','يونيو','يوليو','أغسطس','سبتمبر','أكتوبر','نوفمبر','ديسمبر'])[extract(month from t at time zone 'Asia/Muscat')::int] || ' '
    || extract(year from t at time zone 'Asia/Muscat')::int $$;

create or replace function court_meta_reign() returns trigger language plpgsql security definer set search_path = public as $$
declare o king_reigns; nk profiles; ok profiles; nfam text; ofam text; ord int; term int; nf boolean; of boolean; dur text;
        sig text := E'\n\n' || 'المايستر الأكبر' || E'\n' || 'من القلعة في البلدة القديمة'; b text;
begin
  if new.king is not distinct from old.king then return new; end if;

  -- إغلاق الحكم السابق
  update king_reigns set ended_at = now() where ended_at is null returning * into o;
  if old.king is not null then
    select * into ok from profiles where id = old.king;
    select name_ar into ofam from families where code = ok.family_code;
    of := ok.gender = 'f';
    if o.id is not null then dur := ar_dur(extract(epoch from o.ended_at - o.started_at)::bigint); end if;
  end if;

  -- فتح حكم جديد
  if new.king is not null then
    select * into nk from profiles where id = new.king;
    select name_ar into nfam from families where code = nk.family_code;
    nf := nk.gender = 'f';
    insert into king_reigns (user_id, name, gender, family_code, started_at) values (nk.id, nk.username, nk.gender, nk.family_code, now());
    -- رقم الملك ثابت من أول حكم له، وعودته تُعد حكماً ثانياً وثالثاً
    select count(*) into ord from (select user_id, min(started_at) m from king_reigns where user_id is not null group by user_id) z
     where z.m <= (select min(started_at) from king_reigns where user_id = nk.id);
    select count(*) into term from king_reigns where user_id = nk.id;

    -- الإعلان الملكي لكل الممالك
    b := 'السيدات والسادة في ممالك وستروس السبع،' || E'\n\n'
      || case when term > 1 then 'عاد' else 'جلس' end || case when nf then 'ت ' else ' ' end || nk.username || coalesce(' من ' || nfam, '') || ' اليوم ' || case when term > 1 then 'إلى' else 'على' end || ' العرش الحديدي، '
      || case when nf then 'ملكةً على الممالك السبع، وهي الملكة ' else 'ملكاً على الممالك السبع، وهو الملك ' end || ar_ord(ord, nf) || ' في سجل ملوكها'
      || case when term > 1 then '، وهذا حكم' || case when nf then 'ها ' else 'ه ' end || ar_ord(term) else '' end || '.';
    if ok.id is not null then
      b := b || E'\n\n' || 'وقد خلف' || case when nf then 'ت ' else ' ' end || 'على العرش ' || case when of then 'الملكة ' else 'الملك ' end || ok.username || coalesce(' من ' || ofam, '')
        || coalesce('، بعد حكم دام ' || dur, '') || '.';
    end if;
    b := b || E'\n\n' || 'ودوّنت القلعة اسم' || case when nf then 'ها' else 'ه' end || ' في سجل الملوك. والعرش الحديدي لا يدوم لأحد، ويُعاد النظر فيه كل ليلة، فمن علا نفوذه نفوذ كل من في الممالك جلس عليه.' || sig;
    insert into messages (title, body, sender) values (case when nf then 'تتويج ملكة جديدة على الممالك السبع' else 'تتويج ملك جديد على الممالك السبع' end, b, 'maester');

    -- رسالة الملك الجديد
    if not nk.is_admin then
      perform maester_letter(nk.id,
        case when term > 1
          then 'عد' || case when nf then 'تِ اليوم إلى العرش الحديدي ملكةً' else 'تَ اليوم إلى العرش الحديدي ملكاً' end || ' على الممالك السبع، إذ علا نفوذ' || case when nf then 'كِ' else 'ك' end || ' من جديد نفوذ كل من فيها. '
            || case when nf then 'فأنتِ الملكة ' else 'فأنتَ الملك ' end || ar_ord(ord, nf) || ' في سجل الملوك، وهذا حكم' || case when nf then 'كِ ' else 'ك ' end || ar_ord(term) || ' على العرش، وقد دوّنته القلعة في السجل.'
          else 'تُوِّج' || case when nf then 'تِ اليوم ملكةً' else 'تَ اليوم ملكاً' end || ' على الممالك السبع، إذ علا نفوذ' || case when nf then 'كِ' else 'ك' end || ' نفوذ كل من فيها. '
            || case when nf then 'فأنتِ الملكة ' else 'فأنتَ الملك ' end || ar_ord(ord, nf) || ' الذي يجلس على العرش الحديدي، وقد دوّنت القلعة اسم' || case when nf then 'كِ' else 'ك' end || ' في سجل الملوك.' end
        || E'\n\n' || 'ول' || case when nf then 'كِ' else 'ك' end || ' بالتاج أن ' || case when nf then 'تعيّني يدكِ، وأن تصدري المراسيم الملكية، وأن ترسلي' else 'تعيّن يدك، وأن تصدر المراسيم الملكية، وأن ترسل' end || ' إلى الحرس الليلي من يستحق ذلك.'
        || E'\n\n' || 'ويُعاد النظر في العرش كل ليلة، ف' || case when nf then 'احفظيه بنفوذكِ، فمن تجاوزكِ فيه أخذه منكِ.' else 'احفظه بنفوذك، فمن تجاوزك فيه أخذه منك.' end || sig);
    end if;
  elsif ok.id is not null then
    -- خلا العرش
    insert into messages (title, body, sender) values ('العرش الحديدي شاغر',
      'السيدات والسادة في ممالك وستروس السبع،' || E'\n\n'
      || 'خلا العرش الحديدي اليوم بعد حكم ' || case when of then 'الملكة ' else 'الملك ' end || ok.username || coalesce(' من ' || ofam, '') || coalesce(' الذي دام ' || dur, '')
      || '، إذ لم يبلغ أحد في الممالك ما يؤهله للتاج.' || E'\n\n' || 'وسيبقى العرش شاغراً حتى يعلو نفوذ أحدكم ما يكفي ليجلس عليه.' || sig, 'maester');
  end if;

  -- رسالة الملك السابق
  if ok.id is not null and not ok.is_admin and not ok.banned then
    perform maester_letter(ok.id,
      case when nk.id is not null
        then 'انتقل العرش الحديدي اليوم إلى ' || nk.username || coalesce(' من ' || nfam, '') || '، بعد أن علا نفوذ' || case when nf then 'ها' else 'ه' end || ' نفوذ' || case when of then 'كِ' else 'ك' end || '.'
        else 'خلا العرش الحديدي اليوم، إذ لم يعد نفوذ' || case when of then 'كِ' else 'ك' end || ' يبلغ ما يؤهل للتاج.' end
      || coalesce(E'\n\n' || 'حكم' || case when of then 'تِ' else 'تَ' end || ' الممالك السبع ' || dur || '، من ' || ar_day(o.started_at) || ' إلى ' || ar_day(o.ended_at)
        || '، ودوّنت القلعة أيام حكم' || case when of then 'كِ' else 'ك' end || ' في سجل الملوك.', '')
      || E'\n\n' || 'ويُعاد النظر في العرش كل ليلة، والسبيل إليه مفتوح ل' || case when of then 'كِ' else 'ك' end || ' متى علا نفوذ' || case when of then 'كِ' else 'ك' end || ' من جديد.' || sig);
  end if;
  return new;
end $$;
revoke execute on function court_meta_reign() from public, anon, authenticated;

-- إيقاف الرسالتين القديمتين في التتويج (يبقى خبر التتويج في شريط الأخبار)
do $$
declare d text := pg_get_functiondef('public.crown_court(boolean)'::regprocedure); n text;
begin
  n := regexp_replace(d, 'if m is not null then(\s+insert into direct_messages \(from_id, to_id, body\) values \(m, new_king,)', 'if false then\1');
  n := replace(n, 'if old_king is not null and m is not null and exists', 'if false and old_king is not null and m is not null and exists');
  if position('if false then' in n) = 0 or position('if false and old_king' in n) = 0 then raise exception 'لم يُعثر على موضع التعديل في crown_court'; end if;
  if n <> d then execute n; end if;
end $$;

-- سجل الملوك: رقم ثابت لكل ملك، ورقم الحكم إن عاد
create or replace function admin_kings() returns json language plpgsql stable security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  return coalesce((select json_agg(json_build_object(
      'n', z.n, 'term', z.term, 'terms', z.terms, 'user_id', z.user_id,
      'name', coalesce(p.username, z.name), 'gender', coalesce(p.gender, z.gender),
      'family_code', coalesce(p.family_code, z.family_code), 'family', f.name_ar,
      'started_at', z.started_at, 'ended_at', z.ended_at, 'now', z.ended_at is null,
      'secs', extract(epoch from coalesce(z.ended_at, now()) - z.started_at)::bigint) order by z.started_at desc)
    from (select y.*, dense_rank() over (order by y.first_at, y.who) n
          from (select r.*, coalesce(r.user_id::text, r.id::text) who,
                  min(r.started_at) over (partition by coalesce(r.user_id::text, r.id::text)) first_at,
                  row_number() over (partition by coalesce(r.user_id::text, r.id::text) order by r.started_at) term,
                  count(*) over (partition by coalesce(r.user_id::text, r.id::text)) terms
                from king_reigns r) y) z
    left join profiles p on p.id = z.user_id
    left join families f on f.code = coalesce(p.family_code, z.family_code)), '[]'::json);
end $$;

select 'تم' as "رسائل التتويج";
