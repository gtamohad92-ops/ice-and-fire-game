-- من في الحرس الليلي لا يجلس في البلاط: لا عرش، ولا مجلس صغير، ولا يد للملك (شغّل run_now_219 قبله)

-- 1) توزيع منتصف الليل يستثني من في الحرس الليلي
do $$
declare d text := pg_get_functiondef('public.crown_court(boolean)'::regprocedure); n text := d;
begin
  if position('nw_in(' in d) > 0 then return; end if;
  n := replace(n, 'select max(influence) into top_inf from profiles where not is_admin and not banned;',
                  'select max(influence) into top_inf from profiles where not is_admin and not banned and not nw_in(id);');
  n := replace(n, 'from profiles where not is_admin and not banned and influence > 0', 'from profiles where not is_admin and not banned and influence > 0 and not nw_in(id)');
  n := replace(n, 'from profiles p where not p.is_admin and not p.banned and p.influence > 0', 'from profiles p where not p.is_admin and not p.banned and p.influence > 0 and not nw_in(p.id)');
  if (length(n) - length(replace(n, 'nw_in(', ''))) / 6 < 3 then raise exception 'لم يُعثر على مواضع التعديل في crown_court'; end if;
  execute n;
end $$;

-- 2) يد الملك لا تكون من الحرس الليلي
do $$
declare d text := pg_get_functiondef('public.king_set_hand(uuid)'::regprocedure);
  a text := 'if u.id = kid then raise exception ''لا تستطيع تعيين نفسك''; end if;';
begin
  if position('nw_in(' in d) > 0 then return; end if;
  if position(a in d) = 0 then raise exception 'لم يُعثر على موضع التعديل في king_set_hand'; end if;
  execute replace(d, a, a || '
  if nw_in(u.id) then raise exception ''% في الحرس الليلي على الجدار، فلا يكون يداً للملك حتى يعود'', u.username; end if;');
end $$;

do $$
declare d text := pg_get_functiondef('public.apply_king_hand()'::regprocedure);
  a text := 'if h is null or h = kid or not exists';
begin
  if position('nw_in(' in d) > 0 then return; end if;
  if position(a in d) = 0 then raise exception 'لم يُعثر على موضع التعديل في apply_king_hand'; end if;
  execute replace(d, a, 'if h is null or h = kid or nw_in(h) or not exists');
end $$;

-- 3) إعادة توزيع مقاعد المجلس فوراً (دون المساس بالعرش)
create or replace function court_refill() returns void language plpgsql security definer set search_path = public as $$
begin
  delete from court_snapshot where rk >= 2;
  insert into court_snapshot (id, rk, influence)
    select id, rk + 1, influence from (
      select p.id, p.influence, (row_number() over (order by
          (select count(*) from articles a where a.author_id = p.id and a.status = 'approved' and a.approved_at > now() - interval '30 days') desc,
          p.influence desc, p.created_at))::int rk
      from profiles p where not p.is_admin and not p.banned and p.influence > 0 and not nw_in(p.id)
        and p.id not in (select id from court_snapshot)) x
    where rk + 1 <= 12;
  perform apply_king_hand();
end $$;
revoke execute on function court_refill() from public, anon, authenticated;

-- 4) عند الإرسال إلى الحرس الليلي: يخرج من البلاط فوراً
create or replace function nw_court_leave(p_user uuid) returns void language plpgsql security definer set search_path = public as $$
declare kid uuid := king_id(); kp profiles; u profiles;
begin
  select * into u from profiles where id = p_user;
  -- إن كان يد الملك يُعفى
  if exists (select 1 from king_hand where k = 1 and king = kid and hand = p_user) then
    update king_hand set hand = null, at = now() where k = 1;
    select * into kp from profiles where id = kid;
    perform maester_letter(kid, 'أُرسل ' || u.username || ' إلى الحرس الليلي على الجدار، فسقط عنه منصب يد ' || case when kp.gender = 'f' then 'الملكة، ولكِ أن تعيّني' else 'الملك، ولك أن تعيّن' end || ' يداً غيره.');
    insert into news (body, kind) values ('سقط منصب يد الملك عن ' || u.username || ' بعد إرساله إلى الحرس الليلي', 'maester');
  end if;
  if p_user = kid then
    perform crown_court(true);               -- الملك نفسه: يُعاد النظر في العرش الآن
  elsif exists (select 1 from court_snapshot where id = p_user) then
    perform court_refill();                  -- عضو في البلاط: يُعاد توزيع المقاعد الآن
  end if;
end $$;
revoke execute on function nw_court_leave(uuid) from public, anon, authenticated;

create or replace function nw_terms_court() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.status = 'active' and new.ends_at > now() then perform nw_court_leave(new.user_id); end if;
  return new;
end $$;
drop trigger if exists nw_terms_court on nw_terms;
create trigger nw_terms_court after insert on nw_terms for each row execute function nw_terms_court();

-- 5) إصلاح الحالة الآن
do $$
declare r record;
begin
  for r in select distinct t.user_id from nw_terms t where t.status = 'active' and t.ends_at > now()
             and (exists (select 1 from court_snapshot c where c.id = t.user_id) or exists (select 1 from king_hand h where h.k = 1 and h.hand = t.user_id)) loop
    perform nw_court_leave(r.user_id);
  end loop;
end $$;

select p.username as "من في الحرس الليلي وما زال في البلاط (يجب أن يكون فارغاً)"
from court_snapshot c join profiles p on p.id = c.id where nw_in(c.id);
