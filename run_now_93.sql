-- رسائل تلقائية عند تغيّر سيد العائلة وسيد المملكة في التحديث اليومي
create or replace function refresh_region_lords() returns void
language plpgsql security definer set search_path = public as $$
declare k uuid; r record; first_rl boolean; first_fh boolean;
begin
  select id into k from court_snapshot where rk = 1;
  create temp table if not exists _old_rl (region text, id uuid) on commit drop;
  create temp table if not exists _old_fh (family_code text, id uuid) on commit drop;
  delete from _old_rl; delete from _old_fh;
  insert into _old_rl select region, id from region_lords;
  insert into _old_fh select family_code, id from family_heads;
  first_rl := not exists (select 1 from _old_rl); first_fh := not exists (select 1 from _old_fh);

  delete from region_lords;
  insert into region_lords (region, id, influence)
    select distinct on (f.region) f.region, p.id, p.influence
    from profiles p join families f on f.code = p.family_code
    where not p.is_admin and not p.banned and p.influence > 0 and f.region <> 'أراضي التاج' and p.id is distinct from k
    order by f.region, p.influence desc, p.created_at;
  delete from family_heads;
  insert into family_heads (family_code, id)
    select distinct on (p.family_code) p.family_code, p.id from profiles p
    where not p.is_admin and not p.banned and p.family_code is not null
    order by p.family_code, p.influence desc, p.created_at;

  -- سادة الممالك
  if not first_rl then
    for r in select n.region, n.id new_id, o.id old_id, np.username new_name, np.gender ng, op.gender og, t.title_m, t.title_f
             from region_lords n left join _old_rl o on o.region = n.region
             join profiles np on np.id = n.id left join profiles op on op.id = o.id
             left join region_titles t on t.region = n.region
             where o.id is distinct from n.id loop
      perform maester_letter(r.new_id, case when r.ng = 'f' then 'سيدتي، علا نفوذكِ على أهل ' || r.region || '، فصرتِ منذ اليوم ' || coalesce(r.title_f, 'سيدة ' || r.region) || '.'
        else 'سيدي، علا نفوذك على أهل ' || r.region || '، فصرت منذ اليوم ' || coalesce(r.title_m, 'سيد ' || r.region) || '.' end);
      if r.old_id is not null then
        perform maester_letter(r.old_id, case when r.og = 'f' then 'سيدتي' else 'سيدي' end || '، انتقلت سيادة ' || r.region || ' إلى ' || r.new_name || '، إذ صار نفوذ' || case when r.ng = 'f' then 'ها' else 'ه' end || ' أعلى. والسيادة تعود لمن يعلو نفوذه.');
      end if;
    end loop;
  end if;

  -- سادة العائلات
  if not first_fh then
    for r in select n.family_code, n.id new_id, o.id old_id, np.username new_name, np.gender ng, op.gender og, f.name_ar fam,
                    (select c.name_ar from castles c where c.home_family = n.family_code and c.owner_family = n.family_code order by c.sort limit 1) seat
             from family_heads n left join _old_fh o on o.family_code = n.family_code
             join profiles np on np.id = n.id left join profiles op on op.id = o.id join families f on f.code = n.family_code
             where o.id is distinct from n.id loop
      perform maester_letter(r.new_id, case when r.ng = 'f' then 'سيدتي، صار نفوذكِ الأعلى بين ' || r.fam || '، فصرتِ سيدة العائلة'
          || coalesce('، وتحملين لقب «سيدة ' || r.seat || '» ما دامت العائلة تملك مقرّها', '') || '. ولكِ أن تفتتحي تحالف العائلة وتعيّني حماة قلاعها.'
        else 'سيدي، صار نفوذك الأعلى بين ' || r.fam || '، فصرت سيد العائلة'
          || coalesce('، وتحمل لقب «سيد ' || r.seat || '» ما دامت العائلة تملك مقرّها', '') || '. ولك أن تفتتح تحالف العائلة وتعيّن حماة قلاعها.' end);
      if r.old_id is not null then
        perform maester_letter(r.old_id, case when r.og = 'f' then 'سيدتي' else 'سيدي' end || '، انتقلت سيادة ' || r.fam || ' إلى ' || r.new_name || '، إذ صار نفوذ' || case when r.ng = 'f' then 'ها' else 'ه' end || ' أعلى في العائلة. والسيادة تعود لمن يعلو نفوذه.');
      end if;
    end loop;
  end if;
end $$;
select 'تم' as "رسائل السيادة";
