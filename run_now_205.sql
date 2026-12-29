-- مراقبة الكتابة: المدة الأقل من 10 ثوانٍ مع ضغطات مسجلة تعني صفحة قديمة فيها خلل التسجيل، فلا يُحكم عليها بالسرعة
create or replace function write_verdict(a articles) returns json language plpgsql stable security definer set search_path = public as $$
declare w int := coalesce(a.word_count, array_length(regexp_split_to_array(trim(coalesce(a.body, '')), '\s+'), 1), 0);
  r text[] := '{}'; wpm numeric; kp numeric; secs int := a.write_secs;
begin
  if not a.write_tracked then return null; end if;
  if secs is not null and secs < 10 and a.write_keys is not null then secs := null; end if;
  if secs is null and a.write_keys is null then r := r || 'لم تُسجَّل كتابته في الموقع'::text;
  else
    if secs is not null then
      wpm := w / greatest(secs / 60.0, 0.1);
      if wpm > gs('wr_max_wpm') then r := r || ('كُتب بسرعة '::text || round(wpm)::text || ' كلمة في الدقيقة'); end if;
    end if;
    kp := 100.0 * coalesce(a.write_keys, 0) / greatest(a.write_chars, 1);
    if kp < gs('wr_min_keys') then r := r || ('ضغطاته '::text || round(kp)::text || '٪ فقط من حروفه'); end if;
  end if;
  return json_build_object('secs', secs, 'keys', a.write_keys, 'pastes', coalesce(a.write_pastes, 0), 'chars', a.write_chars, 'words', w,
    'sus', coalesce(array_length(r, 1), 0) > 0, 'why', to_json(r));
end $$;
revoke execute on function write_verdict(articles) from public, anon, authenticated;
select 'تم' as "تصحيح الحكم";
