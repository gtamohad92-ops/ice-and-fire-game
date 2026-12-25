-- عطية الملك تُدفع من خزينة التاج لا من خزينة الملك، ولها حد يحدده المايستر
insert into game_settings (key, value, label, grp, sort, min_v, max_v) values
  ('decree_gift_max', 10, 'أقصى عطية الملك لكل لاعب (أيائل)، تُدفع من خزينة التاج', 'war', 30, 1, 70)
on conflict (key) do nothing;
do $$ declare src text;
begin
  src := pg_get_functiondef('propose_decree'::regproc);
  src := replace(src, 'p_per_player_stag > 70 then raise exception ''العطية من 1 إلى 70 أيلاً لكل لاعب''',
                      'p_per_player_stag > gs(''decree_gift_max'') then raise exception ''العطية من 1 إلى % أيائل لكل لاعب'', gs(''decree_gift_max'')::int');
  execute src;
  src := pg_get_functiondef('enact_decree(bigint)'::regprocedure);
  src := replace(src, '    if n = 0 or (select treasury_stars from profiles where id = d.king_id) < cost then
      update royal_decrees set status = ''rejected'', note = ''خزينة الملك لا تكفي للعطية'' where id = p_id; return;
    end if;
    update profiles set treasury_stars = treasury_stars - cost where id = d.king_id;
', '');
  src := replace(src, '''عطية الملك: من خزينة الملك إلى كل ''', '''عطية الملك: من خزينة التاج إلى كل ''');
  execute src;
end $$;
select case when position('treasury_stars - cost' in pg_get_functiondef('enact_decree(bigint)'::regprocedure)) = 0 then 'العطية من خزينة التاج' else 'لم يتغير' end as "النتيجة";
