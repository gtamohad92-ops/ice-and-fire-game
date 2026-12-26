-- الملك فوق العائلات: لا يحمي قلعة ولا يكون سيد عائلة ما دام على العرش، ويعود إليها بنفوذه إذا سقط
create or replace function king_vacate() returns void
language plpgsql security definer set search_path = public as $$
declare kid uuid := king_id(); c record; g text;
begin
  if kid is null then return; end if;
  select gender into g from profiles where id = kid;
  for c in select id, name_ar from castles where holder_id = kid loop
    update castles set holder_id = null where id = c.id;
    perform maester_letter(kid, 'لأن' || case when g = 'f' then 'كِ الملكة صرتِ فوق العائلات، فتركتِ' else 'ك الملك صرتَ فوق العائلات، فتركتَ' end ||
      ' حماية ' || c.name_ar || '، وعادت إلى حرس عائلتها حتى يعيّن سيد العائلة حامياً لها.');
    insert into news (body, kind) values (c.name_ar || ' عادت إلى حرس العائلة بعد تتويج حاميها', 'castle');
  end loop;
end $$;

-- لا يتولى الملك حماية قلعة ما دام على العرش
create or replace function castles_no_king() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.holder_id is not null and new.holder_id is distinct from old.holder_id and new.holder_id = king_id() then
    raise exception 'الملك فوق العائلات، فلا يحمي قلعة ما دام على العرش';
  end if;
  return new;
end $$;
drop trigger if exists trg_castles_no_king on castles;
create trigger trg_castles_no_king before update of holder_id on castles for each row execute function castles_no_king();

-- سيادة العائلات: يُستثنى الملك
do $$
declare d text := pg_get_functiondef('public.refresh_region_lords()'::regprocedure); n text;
begin
  if position('king_id()' in d) > 0 then return; end if;
  n := regexp_replace(d, '(where p\.family_code = o\.family_code and not p\.banned)', '\1 and p.id is distinct from king_id()');
  n := regexp_replace(n, '(and not exists \(select 1 from family_head_bans b where b\.user_id = p\.id\))(\s*order by p\.family_code)', '\1 and p.id is distinct from king_id()\2');
  if position('king_id()' in n) = 0 then raise exception 'لم يُعثر على موضع التعديل في refresh_region_lords'; end if;
  execute n;
end $$;

-- عند التتويج: يترك الملك قلعته
do $$
declare d text := pg_get_functiondef('public.crown_court(boolean)'::regprocedure);
begin
  if position('king_vacate' in d) > 0 then return; end if;
  if position('  perform apply_king_hand();' in d) = 0 then raise exception 'شغّل run_now_164 أولاً'; end if;
  execute replace(d, '  perform apply_king_hand();', '  perform apply_king_hand();' || chr(10) || '  perform king_vacate();');
end $$;

-- يُطبّق الآن على الملك الحالي
select king_vacate();
select refresh_region_lords();
select 'تم' as "الملك فوق العائلات";
