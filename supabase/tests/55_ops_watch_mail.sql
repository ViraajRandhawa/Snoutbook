-- An alert before the day's mails run out, and when sign-up and reset mails come too fast.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select plan(14);

create function pg_temp.u(i int) returns uuid language sql immutable as
  $$ select ('00000000-0000-4000-8000-' || lpad(i::text, 12, '0'))::uuid $$;
create function pg_temp.open_mail() returns text language sql as
  $$ select coalesce(string_agg(fingerprint || ' ' || severity || ' ' || title, '; ' order by fingerprint), 'none')
       from public.ops_open where fingerprint like 'mail:%' $$;
delete from mails_sent;

-- 20 people sign up by e-mail; 60 more by Apple, no mail.
insert into auth.users (id, email, confirmation_sent_at)
select pg_temp.u(i), 'u' || i || '@example.com', now() from generate_series(1, 20) i;
insert into auth.users (id, email) select pg_temp.u(i), 'u' || i || '@example.com' from generate_series(21, 80) i;
select ops_watch_mail();
select is(pg_temp.open_mail(), 'none', '20 mails: nothing');

-- One of them asks for a new password again and again: Auth keeps only the last time.
do $$ begin for i in 1..8 loop
  update auth.users set recovery_sent_at = now() + make_interval(secs => i) where id = pg_temp.u(1);
end loop; end $$;
update auth.users set recovery_sent_at = recovery_sent_at, updated_at = now() where id = pg_temp.u(1);
select is((select sum(n)::int from mails_sent), 28, 'each mail counts, a change without one doesn''t');
select ops_watch_mail();
select ops_watch_mail();
select is(pg_temp.open_mail(), 'mail:hour urgent Sign-up and reset mails: 28 in the last hour; past 30 Supabase refuses them',
  '28 in an hour: an alert, once');

delete from mails_sent where ctid in (select ctid from mails_sent limit 8);
select ops_watch_mail();
select isnt(pg_temp.open_mail(), 'none', '20: still open, so it can''t come and go around 28');
delete from mails_sent where ctid in (select ctid from mails_sent limit 1);
select ops_watch_mail();
select is(pg_temp.open_mail(), 'none', '19: cleared');
delete from mails_sent;

-- Our own mails count for the day too.
insert into welcome_emails (user_id, sent_at) select pg_temp.u(i), now() from generate_series(1, 60) i
on conflict (user_id) do update set sent_at = excluded.sent_at;
select ops_watch_mail();
select is(pg_temp.open_mail(), 'mail:day high Mails today: 60 of 100', '60 of the day''s 100');

-- What went out stays counted when its account goes.
delete from auth.users where id in (select pg_temp.u(i) from generate_series(41, 50) i);
select is((select sum(n)::int from mails_sent), 60, 'ten accounts deleted: still 60');

-- Upkeep's notices to us: two reports mails. Its other notes are no mails.
insert into upkeep_state (key, at) values ('reports_mail', now()), ('signups', now())
on conflict (key) do update set at = excluded.at;
update upkeep_state set at = now() + interval '1 second' where key in ('reports_mail', 'signups');
select is((select sum(n)::int from mails_sent), 62, 'upkeep''s notices count');

-- A changed address: Auth writes to the old one and the new one.
update auth.users set email_change_sent_at = now() where id in (select pg_temp.u(i) from generate_series(1, 9) i);
select ops_watch_mail();
select is(pg_temp.open_mail(), 'mail:day high Mails today: 60 of 100; mail:refused urgent '
  || 'Mails today: 80 of 100. Past 100, sign-up and reset mails are refused until 00:00 UTC', '80: a second alert');

update mails_sent set at = at - interval '1 day';
select ops_watch_mail();
select is(pg_temp.open_mail(), 'none', 'a new day: cleared');

update mails_sent set at = at - interval '2 days';
select ops_watch_mail();
select is((select count(*)::int from mails_sent), 0, 'the counts go after two days');

select ok(not has_function_privilege('authenticated', 'public.ops_watch_mail()', 'execute'), 'not for clients');
select ok(not has_table_privilege('authenticated', 'public.mails_sent', 'select'), 'nor are the counts');
select is((select schedule from cron.job where jobname = 'snoutbook-ops-watch-mail'), '*/5 * * * *', 'every five minutes');

select * from finish();
rollback;
