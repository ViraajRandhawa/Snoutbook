-- Duet security review 2026-12-11, Low items.
-- L6: any signed-in user read every dog's scores row, deleted and held dogs included.
-- Now the same rule as anon (20261210000400_anon_read.sql): only dogs they may see.
drop policy dog_scores_read on public.dog_scores;
create policy dog_scores_read on public.dog_scores for select to authenticated
  using (public.dog_visible(dog_id));

-- L9: a report kept its reporter's id after that account was deleted. Report holds already
-- ignore reporters who no longer exist (report_counts), so the id is of no further use.
-- The index serves this and the per-reporter daily cap in tg_report.
create index if not exists reports_reporter on public.reports (reporter_id);

create or replace function public.tg_user_gone_reports() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  update public.reports set reporter_id = null where reporter_id = old.id;
  return old;
end $$;
revoke all on function public.tg_user_gone_reports() from public, anon, authenticated;
create trigger user_gone_reports after delete on auth.users
  for each row execute function public.tg_user_gone_reports();
