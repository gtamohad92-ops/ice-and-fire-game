-- أخبار المغدفة للاعبين المسجلين فقط (الزائر لا يستطيع قراءتها)
revoke select on news from anon;
drop policy if exists "news readable" on news;
create policy "news readable" on news for select to authenticated using (true);
