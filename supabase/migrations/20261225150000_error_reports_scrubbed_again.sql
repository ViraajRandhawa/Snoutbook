-- The privacy policy (3.1) says web addresses, email addresses, keys, identifiers and long
-- numbers are taken out of an error report on the phone and again by Snoutbook. _scrub
-- (20261211101300) took out email addresses, sign-in tokens and keys of 32 characters or
-- more. It now has the phone's rules (scrubReport, app/lib/core/errors/crash_reporter.dart),
-- in the same order, and three of its own: wss:// and www. addresses, the 20-character
-- identifiers the AI service gives a scan, and numbers longer than a phone's.
create or replace function public._scrub(t text, n int) returns text
language plpgsql immutable set search_path = public as $$
declare
  -- Cut first (a little over, so a token at the edge is still recognised), so a huge
  -- message costs no more than a short one.
  s text := left(coalesce(t, ''), n + 256);
begin
  s := regexp_replace(s, '(https?|wss?)://\S+|\mwww\.\S+', '<url>', 'gi');
  -- Postgres puts a row's values in its errors: Key (username)=(asha), and the whole row.
  s := regexp_replace(s, '\)=\([^)]*\)', ')=(<value>)', 'g');
  s := regexp_replace(s, 'Failing row contains \([^\n]*\)', 'Failing row contains (<row>)', 'g');
  s := regexp_replace(s, '[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}', '<email>', 'g');
  s := regexp_replace(s, 'eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]*', '<jwt>', 'g');
  s := regexp_replace(s, '[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}', '<id>', 'g');
  -- Ten digits or more, spaced or not. Not a line number, a duration or part of a word.
  s := regexp_replace(s, '(?<![\w:.])\+?\d(?:[ -]?\d){9,}(?![\w:])', '<number>', 'g');
  -- 24+ characters with a digit: keys and hashes, not long Dart names. A "/" ends a run,
  -- so file paths in stacks stay. Then base64 with "/" in it.
  s := regexp_replace(s, '(?=[A-Za-z0-9+_=-]*[0-9])[A-Za-z0-9+_=-]{24,}', '<redacted>', 'g');
  s := regexp_replace(s, '(?=[A-Za-z0-9+/=]*[0-9])(?=[A-Za-z0-9+/=]*[+=])[A-Za-z0-9+/=]{40,}', '<redacted>', 'g');
  -- Exactly 20 letters and digits, with a small letter, a capital and a digit among them.
  s := regexp_replace(s,
    '(?<![A-Za-z0-9_])(?=[A-Za-z]*[0-9])(?=[A-Z0-9]*[a-z])(?=[a-z0-9]*[A-Z])[A-Za-z0-9]{20}(?![A-Za-z0-9_])',
    '<id>', 'g');
  return left(s, n);
end $$;

-- Once, for the reports there are now (kept 30 days) and the alerts made from them (90 days).
update public.app_errors set message = _scrub(message, 1000), stack = _scrub(stack, 6000)
 where message <> _scrub(message, 1000) or stack <> _scrub(stack, 6000);
update public.ops_alerts set detail = jsonb_set(detail, '{message}', to_jsonb(_scrub(detail ->> 'message', 300)))
 where kind = 'app_error' and detail ->> 'message' <> _scrub(detail ->> 'message', 300);
