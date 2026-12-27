-- الملك لا يشارك في حرب الممالك (لا يتبرع بجنوده)، فهو فوق الممالك كلها
do $$
declare d text := pg_get_functiondef('public.kw_my_recruit()'::regprocedure); n text;
begin
  if position('king_id()' in d) > 0 then return; end if;
  n := replace(d, 'if s.id is null or me.id is null then return null; end if;', 'if s.id is null or me.id is null or me.id = king_id() then return null; end if;');
  if n = d then raise exception 'لم يُعثر على موضع التعديل في kw_my_recruit'; end if;
  execute n;
end $$;
select 'تم' as "الملك وحرب الممالك";
