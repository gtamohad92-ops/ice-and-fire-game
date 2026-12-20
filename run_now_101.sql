-- سادة الممالك: حامي عاصمة المملكة / سادة العائلات: الأكثر كتابة في الشهر
create table if not exists lords_meta (k int primary key);
alter table lords_meta enable row level security;
create table if not exists region_capitals (region text primary key, home_family text not null);
insert into region_capitals values ('الشمال','house_stark'),('أراضي الثالوث','house_tully'),('أراضي العاصفة','house_baratheon'),
  ('جزر الحديد','house_greyjoy'),('دورن','house_martell'),('أراضي الغرب','house_lannister'),('منطقة المرعى','house_tyrell'),('وادي آرن','house_arryn')
on conflict (region) do update set home_family = excluded.home_family;
alter table region_capitals enable row level security;
drop policy if exists "read capitals" on region_capitals;
create policy "read capitals" on region_capitals for select using (true);
grant select on region_capitals to anon, authenticated;

create or replace function refresh_region_lords() returns void
language plpgsql security definer set search_path = public as $$
declare k uuid; r record; first_rl boolean; first_fh boolean;
begin
    create temp table if not exists _old_rl (region text, id uuid) on commit drop;
  create temp table if not exists _old_fh (family_code text, id uuid) on commit drop;
  delete from _old_rl; delete from _old_fh;
  insert into _old_rl select region, id from region_lords;
  insert into _old_fh select family_code, id from family_heads;
  first_rl := not exists (select 1 from lords_meta); first_fh := first_rl;

  delete from region_lords;
  insert into region_lords (region, id, influence)
    select rc.region, p.id, p.influence
    from region_capitals rc join castles c on c.home_family = rc.home_family
    join profiles p on p.id = c.holder_id
    where not p.is_admin and not p.banned;
  delete from family_heads;
  insert into family_heads (family_code, id)
    select distinct on (p.family_code) p.family_code, p.id from profiles p
    where not p.is_admin and not p.banned and p.family_code is not null
    order by p.family_code,
      (select count(*) from articles a where a.author_id = p.id and a.status = 'approved' and a.approved_at > now() - interval '30 days') desc,
      p.influence desc, p.created_at;

  -- سادة الممالك
  if not first_rl then
    for r in select n.region, n.id new_id, o.id old_id, np.username new_name, np.gender ng, op.gender og, t.title_m, t.title_f, np.family_code nfam, op.family_code ofam, ccap.name_ar cap
             from region_lords n left join _old_rl o on o.region = n.region
             join profiles np on np.id = n.id left join profiles op on op.id = o.id
             left join region_titles t on t.region = n.region
             left join region_capitals rcap on rcap.region = n.region left join castles ccap on ccap.home_family = rcap.home_family
             where o.id is distinct from n.id loop
      perform maester_letter(r.new_id, '§lord:' || jsonb_build_object('gain', true, 'k', 'realm', 'family', r.nfam,
        'title', case when r.ng = 'f' then coalesce(r.title_f, 'سيدة ' || r.region) else coalesce(r.title_m, 'سيد ' || r.region) end,
        'text', case when r.ng = 'f' then 'صرتِ حامية ' || r.cap || '، عاصمة ' || r.region || '، فصرتِ منذ اليوم ' || coalesce(r.title_f, 'سيدة ' || r.region) || '.'
        else 'صرتَ حامي ' || r.cap || '، عاصمة ' || r.region || '، فصرت منذ اليوم ' || coalesce(r.title_m, 'سيد ' || r.region) || '.' end)::text);
      if r.old_id is not null then
        perform maester_letter(r.old_id, '§lord:' || jsonb_build_object('gain', false, 'k', 'realm', 'family', r.ofam, 'fam', r.region,
          'text', 'انتقلت سيادة ' || r.region || ' إلى ' || r.new_name || '، بعد أن صار' || case when r.ng = 'f' then 'ت حامية ' else ' حامي ' end || r.cap || '. والسيادة على المملكة لمن يحمي عاصمتها.')::text);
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
      perform maester_letter(r.new_id, '§lord:' || jsonb_build_object('gain', true, 'k', 'head', 'family', r.family_code,
        'title', case when r.seat is not null then (case when r.ng = 'f' then 'سيدة ' else 'سيد ' end) || r.seat else (case when r.ng = 'f' then 'سيدة ' else 'سيد ' end) || r.fam end,
        'text', case when r.ng = 'f' then 'كنتِ أكثر أبناء ' || r.fam || ' كتابةً في الشهر الأخير، فصرتِ سيدة العائلة'
          || coalesce('، وتحملين لقب «سيدة ' || r.seat || '» ما دامت العائلة تملك مقرّها', '') || '. ولكِ أن تفتتحي تحالف العائلة وتعيّني حماة قلاعها.'
        else 'كنتَ أكثر أبناء ' || r.fam || ' كتابةً في الشهر الأخير، فصرت سيد العائلة'
          || coalesce('، وتحمل لقب «سيد ' || r.seat || '» ما دامت العائلة تملك مقرّها', '') || '. ولك أن تفتتح تحالف العائلة وتعيّن حماة قلاعها.' end)::text);
      if r.old_id is not null then
        perform maester_letter(r.old_id, '§lord:' || jsonb_build_object('gain', false, 'k', 'head', 'family', r.family_code, 'fam', r.fam,
          'text', 'انتقلت سيادة ' || r.fam || ' إلى ' || r.new_name || '، إذ صار' || case when r.ng = 'f' then 'ت' else '' end || ' أكثر أبناء العائلة كتابةً في الشهر الأخير. والسيادة لمن يخدم عائلته بقلمه.')::text);
      end if;
    end loop;
  end if;
  insert into lords_meta values (1) on conflict do nothing;
end $$;

-- تطبيق القاعدة الجديدة الآن دون رسائل (أول تطبيق)
delete from lords_meta;
select refresh_region_lords();
select 'تم' as "السيادة الجديدة";
