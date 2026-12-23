-- تفاصيل الحملات للمايستر
CREATE OR REPLACE FUNCTION public.admin_campaigns()
 RETURNS json
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare r json;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  perform resolve_campaigns();
  select coalesce(json_agg(x order by (x.status = 'gathering') desc, x.created_at desc), '[]'::json) into r from (
    select cp.id, cp.status, cp.created_at, cp.strikes_at, cp.resolved_at, cp.attack, cp.defense, cp.note,
           c.name_ar castle, c.region, c.owner_family, (select name_ar from families where code = c.owner_family) owner_name,
           (select username from profiles where id = c.holder_id) holder_name,
           ld.id leader_id, ld.username leader_name, ld.gender leader_gender, cp.family_code, (select name_ar from families where code = cp.family_code) leader_family, cp.alliance, case when cp.alliance then alliance_name(cp.family_code) end alliance_name, case when cp.status = 'gathering' then castle_defense(c.id) end def_now,
           (select json_agg(json_build_object('id', p.id, 'name', p.username, 'family', p.family_code, 'status', m.status,
                    'leader', p.id = cp.leader_id, 'atk', coalesce(m.atk, (army_power(p.id)).atk), 'losses', m.losses, 'invited_at', m.invited_at, 'joined_at', m.joined_at, 'fname', (select name_ar from families where code = p.family_code))
                    order by (p.id = cp.leader_id) desc, m.invited_at)
              from campaign_members m join profiles p on p.id = m.user_id where m.campaign_id = cp.id) members
    from campaigns cp join castles c on c.id = cp.castle_id join profiles ld on ld.id = cp.leader_id
    where cp.status = 'gathering' or cp.created_at > now() - interval '14 days') x;
  return r;
end $function$;

select 'تم' as "تفاصيل الحملات";
