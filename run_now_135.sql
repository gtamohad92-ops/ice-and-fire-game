-- رسائل الدورات بلا «كينجزلاندينج»، والموعد بالتاريخ وحده (العدّاد في صفحة البطولة يُظهر لكل لاعب الوقت الباقي)
create or replace function ar_when(p timestamptz) returns text language plpgsql immutable as $$
declare l timestamp := p at time zone 'Asia/Muscat'; h int := extract(hour from l)::int; mi int := extract(minute from l)::int;
begin
  return (array['الأحد','الاثنين','الثلاثاء','الأربعاء','الخميس','الجمعة','السبت'])[extract(dow from l)::int + 1] || ' ' || extract(day from l)::int || ' '
    || (array['يناير','فبراير','مارس','أبريل','مايو','يونيو','يوليو','أغسطس','سبتمبر','أكتوبر','نوفمبر','ديسمبر'])[extract(month from l)::int]
;
end $$;
do $$ declare src text;
begin
  src := pg_get_functiondef('admin_tourney_save(text,text,timestamptz,timestamptz,bigint,bigint,boolean)'::regprocedure);
  src := replace(src, 'wh := case when pl is not null then ''في '' || pl else ''في ساحة كينجزلاندينج'' end;', 'wh := case when pl is not null then ''في '' || pl || '' '' else '''' end;');
  src := replace(src, '''»، وتُقام '' || wh || '' '' || ar_when', '''»، وتُقام '' || wh || ar_when');
  src := replace(src, '''»، وتُقام الآن '' || wh || '' '' || ar_when', '''»، وتُقام الآن '' || wh || ar_when');
  execute src;
end $$;
select 'تم' as "رسائل الدورات";
