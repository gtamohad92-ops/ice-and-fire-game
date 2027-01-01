-- آراء القلعة: رد واحد لكل لاعب، ومكافأة جديدة تصل في رسالة من المايستر الأكبر
update game_settings set value = 98 where key = 'castle_reply_stars';
update game_settings set value = 20 where key = 'castle_reply_wood';
update game_settings set value = 20 where key = 'castle_reply_grain';
update game_settings set value = 10 where key = 'castle_reply_iron';

do $$
declare d text := pg_get_functiondef('public.add_comment(bigint,text,bigint)'::regprocedure); n text := d;
  a1 text := 'insert into article_comments (article_id, author_id';
  a2 text := 'perform gift_apply(me.id, gs(''castle_reply_stars'')::bigint, gs(''castle_reply_wood'')::int, gs(''castle_reply_iron'')::int, gs(''castle_reply_grain'')::int, 0, ''{}''::jsonb, 0);';
begin
  if position('castle_one_reply' in n) = 0 then
    if position(a1 in n) = 0 then raise exception 'لم يُعثر على موضع الرد في add_comment'; end if;
    n := replace(n, a1, '-- castle_one_reply
  if a.category = ''castle'' and not me.is_admin and exists (select 1 from profiles where id = a.author_id and is_admin)
     and (exists (select 1 from castle_reply_rewards r where r.article_id = a.id and r.user_id = me.id)
          or exists (select 1 from article_comments c where c.article_id = a.id and c.author_id = me.id)) then
    raise exception ''%'', case when me.gender = ''f'' then ''رددتِ'' else ''رددتَ'' end || '' على هذا الرأي من قبل، ولكل لاعب رد واحد على كل رأي من آراء القلعة'';
  end if;
  ' || a1);
  end if;
  if position('castle_reply_letter' in n) = 0 then
    if position(a2 in n) = 0 then raise exception 'لم يُعثر على موضع المكافأة في add_comment'; end if;
    n := replace(n, a2, a2 || '
      -- castle_reply_letter
      insert into direct_messages (from_id, to_id, body) values (maester_id(), me.id, ''§gift:'' || jsonb_build_object(''maester'', true,
        ''stars'', gs(''castle_reply_stars'')::bigint, ''wood'', gs(''castle_reply_wood'')::int, ''iron'', gs(''castle_reply_iron'')::int, ''grain'', gs(''castle_reply_grain'')::int,
        ''horses'', 0, ''units'', ''{}''::jsonb, ''inf'', gs(''castle_reply_inf'')::int,
        ''note'', ''شكراً على ردّ'' || case when me.gender = ''f'' then ''كِ'' else ''ك'' end || '' على رأي القلعة «'' || a.title || ''»، وهذه مكافأته.'')::text);');
  end if;
  if n <> d then execute n; end if;
end $$;

do $$
declare d text := pg_get_functiondef('public.castle_topic_info(bigint)'::regprocedure);
  a text := '''claimed'', exists (select 1 from castle_reply_rewards r where r.article_id = a.id and r.user_id = auth.uid()),';
begin
  if position('''replied''' in d) > 0 then return; end if;
  if position(a in d) = 0 then raise exception 'لم يُعثر على موضع التعديل في castle_topic_info'; end if;
  execute replace(d, a, a || '
    ''replied'', exists (select 1 from castle_reply_rewards r where r.article_id = a.id and r.user_id = auth.uid()) or exists (select 1 from article_comments c where c.article_id = a.id and c.author_id = auth.uid()),');
end $$;

select 'تم' as "رد واحد في آراء القلعة";
