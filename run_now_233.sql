-- تعديل مدة خدمة من في الحرس الليلي، مع رسالة له (شغّل run_now_219 و run_now_224 قبله)
create table if not exists nw_term_changes (
  id bigserial primary key,
  term_id bigint not null references nw_terms(id) on delete cascade,
  old_ends timestamptz not null,
  new_ends timestamptz not null,
  at timestamptz not null default now());
alter table nw_term_changes enable row level security;

create or replace function admin_nw_extend(p_term bigint, p_hours int) returns void language plpgsql security definer set search_path = public as $$
declare t nw_terms; u profiles; ne timestamptz; f boolean; hh int; tm text; dd int; hr int; dur text;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  select * into t from nw_terms where id = p_term and status = 'active' and ends_at > now() for update;
  if not found then raise exception 'هذه الخدمة غير قائمة'; end if;
  if p_hours is null or p_hours < 1 then raise exception 'اختر مدة ساعة على الأقل، أو أعده من الجدار'; end if;
  if p_hours > gs('nw_max_days')::int * 24 then raise exception 'أقصى مدة % أيام', gs('nw_max_days')::int; end if;
  ne := now() + make_interval(hours => p_hours);
  insert into nw_term_changes (term_id, old_ends, new_ends) values (t.id, t.ends_at, ne);
  update nw_terms set ends_at = ne, days = greatest(1, ceil(extract(epoch from ne - started_at) / 86400))::int where id = t.id;
  select * into u from profiles where id = t.user_id; f := u.gender = 'f';
  hh := extract(hour from ne at time zone 'Asia/Muscat')::int;
  dd := p_hours / 24; hr := p_hours % 24;
  dur := concat_ws(' و', case when dd > 0 then ar_count(dd, 'يوم واحد', 'يومين', 'أيام', 'يوماً') end, case when hr > 0 then ar_count(hr, 'ساعة واحدة', 'ساعتين', 'ساعات', 'ساعة') end);
  dur := replace(dur, ' و', ' و');
  tm := to_char(ne at time zone 'Asia/Muscat', 'FMHH12:MI') || ' ' || case when hh < 12 then 'صباحاً' else 'مساءً' end;
  perform maester_letter(t.user_id,
    'عُدّلت مدة خدمت' || case when f then 'كِ' else 'ك' end || ' في الحرس الليلي على الجدار. '
    || case when ne > t.ends_at then 'مُدّدت' else 'قُصّرت' end || ' المدة، فصارت خدمت' || case when f then 'كِ' else 'ك' end
    || ' تنتهي يوم ' || ar_day(ne) || ' الساعة ' || tm || '، أي بعد ' || dur || ' من الآن.'
    || E'\n\n' || 'فإذا انتهت عد' || case when f then 'تِ' else 'تَ' end || ' إلى عائلت' || case when f then 'كِ' else 'ك' end || ' وكل ما تملك' || case when f then 'ين' else '' end || '.'
    || E'\n\n' || 'المايستر الأكبر' || E'\n' || 'من القلعة في البلدة القديمة');
end $$;
revoke execute on function admin_nw_extend(bigint, int) from public, anon;
grant execute on function admin_nw_extend(bigint, int) to authenticated;

-- عدد التعديلات في لوحة المايستر
do $$
declare d text := pg_get_functiondef('public.admin_nw()'::regprocedure);
begin
  if position('nw_term_changes' in d) = 0 then
    if position('''wounded'', t.wounded,' in d) = 0 then raise exception 'لم يُعثر على موضع التعديل في admin_nw'; end if;
    execute replace(d, '''wounded'', t.wounded,', '''wounded'', t.wounded, ''changed'', (select count(*) from nw_term_changes c where c.term_id = t.id),');
  end if;
end $$;

select 'تم' as "تعديل مدة الحرس الليلي";
