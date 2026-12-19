-- مراقبة الحملات للمايستر الأكبر
create or replace function admin_campaigns() returns json
language plpgsql security definer set search_path = public as $$
declare r json;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  perform resolve_campaigns();
  select coalesce(json_agg(x order by (x.status = 'gathering') desc, x.created_at desc), '[]'::json) into r from (
    select cp.id, cp.status, cp.created_at, cp.strikes_at, cp.resolved_at, cp.attack, cp.defense, cp.note,
           c.name_ar castle, c.region, c.owner_family, (select name_ar from families where code = c.owner_family) owner_name,
           (select username from profiles where id = c.holder_id) holder_name,
           ld.id leader_id, ld.username leader_name, cp.family_code,
           (select json_agg(json_build_object('id', p.id, 'name', p.username, 'family', p.family_code, 'status', m.status,
                    'leader', p.id = cp.leader_id, 'atk', coalesce(m.atk, (army_power(p.id)).atk), 'losses', m.losses)
                    order by (p.id = cp.leader_id) desc, m.invited_at)
              from campaign_members m join profiles p on p.id = m.user_id where m.campaign_id = cp.id) members
    from campaigns cp join castles c on c.id = cp.castle_id join profiles ld on ld.id = cp.leader_id
    where cp.status = 'gathering' or cp.created_at > now() - interval '14 days') x;
  return r;
end $$;

create or replace function admin_cancel_campaign(p_id bigint, p_refund boolean) returns void
language plpgsql security definer set search_path = public as $$
declare cp campaigns; cname text; mem record;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  select * into cp from campaigns where id = p_id for update;
  if not found or cp.status <> 'gathering' then raise exception 'الحملة انتهت'; end if;
  select name_ar into cname from castles where id = cp.castle_id;
  update campaigns set status = 'cancelled', resolved_at = now(), note = 'ألغاها المايستر الأكبر' where id = cp.id;
  for mem in select m.user_id from campaign_members m where m.campaign_id = cp.id and m.status = 'joined' loop
    if p_refund then
      update profiles set treasury_stars = treasury_stars + gs('attack_cost') + case when mem.user_id = cp.leader_id then gs('camp_cost') else 0 end where id = mem.user_id;
    end if;
    perform maester_letter(mem.user_id, 'أُلغيت الحملة على ' || cname || ' بأمر المايستر الأكبر' || case when p_refund then '، ورُدّ إليك ما دفعت.' else '.' end);
  end loop;
end $$;
grant execute on function admin_campaigns(), admin_cancel_campaign(bigint, boolean) to authenticated;
select 'تم' as "مراقبة الحملات";
