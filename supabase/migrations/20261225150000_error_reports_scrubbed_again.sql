-- The privacy policy (3.1) says web addresses, email addresses, keys, identifiers and long
-- numbers are taken out of an error report on the phone and again by Snoutbook. _scrub
-- (20261211101300) took out email addresses, sign-in tokens and keys of 32 characters or
-- more. It now has the phone's rules (scrubReport, app/lib/core/errors/crash_reporter.dart),
-- in the same order, and more of its own: wss:// and www. addresses, the 20-character
-- identifiers the AI service gives a scan, numbers longer than a phone's, keys with
-- slashes in them, and a database error's values also when the text was cut off in them.
create or replace function public._scrub(t text, n int) returns text
language plpgsql immutable set search_path = public as $$
declare
  -- Cut first (a little over, so a token at the edge is still recognised), so a huge
  -- message costs no more than a short one.
  s text := left(coalesce(t, ''), n + 256);
begin
  s := regexp_replace(s, '(https?|wss?)://\S+|\mwww\.\S+', '<url>', 'gi');
  -- Postgres puts a row's values in its errors: Key (username)=(asha), to the last bracket
  -- of the line, or to its end when the text was cut off. And the whole row: that goes to
  -- the end of the text, since the values may have line breaks.
  s := regexp_replace(s, '\)=\([^\n]*\)', ')=(<value>)', 'g');
  s := regexp_replace(s, '\)=\((?!<value>\))[^\n]*', ')=(<value>)', 'g');
  s := regexp_replace(s, 'Failing row contains \(.*', 'Failing row contains (<row>)');
  s := regexp_replace(s, '[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}', '<email>', 'g');
  s := regexp_replace(s, 'eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]*', '<jwt>', 'g');
  s := regexp_replace(s, '[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}', '<id>', 'g');
  -- Ten digits or more, spaced or not. Not a line number, a fraction or part of a word.
  s := regexp_replace(s, '(?<![\w:])(?<!\d\.)\+?\d(?:[ -]?\d){9,}(?![\w:])', '<number>', 'g');
  -- 24+ characters with a digit: keys and hashes, not long Dart names. A "/" ends a run,
  -- so file paths in stacks stay. Then base64 with "/" in it.
  s := regexp_replace(s, '(?=[A-Za-z0-9+_=-]*[0-9])[A-Za-z0-9+_=-]{24,}', '<redacted>', 'g');
  s := regexp_replace(s, '(?=[A-Za-z0-9+/=]*[0-9])(?=[A-Za-z0-9+/=]*[+=])[A-Za-z0-9+/=]{40,}', '<redacted>', 'g');
  -- Other keys and hashes with "/" in them: 32+ characters with a small letter, a capital
  -- and a digit that are not the path of a Dart file; and the rule there was before.
  s := regexp_replace(s,
    '(?<![A-Za-z0-9+/_=-])(?=[A-Za-z0-9+/_=-]*[0-9])(?=[A-Za-z0-9+/_=-]*[A-Z])(?=[A-Za-z0-9+/_=-]*[a-z])'
    '[A-Za-z0-9+/_=-]{32,}(?![A-Za-z0-9+/_=-]|\.dart)', '<redacted>', 'g');
  s := regexp_replace(s, '(?=[A-Za-z_-]*[0-9])[A-Za-z0-9+/_=-]{32,}', '<redacted>', 'g');
  -- Exactly 20 letters and digits, small and capital, with a digit or at least 8 capitals:
  -- a random identifier, not a class name.
  s := regexp_replace(s,
    '(?<![A-Za-z0-9_])(?=[A-Z0-9]*[a-z])(?=[a-z0-9]*[A-Z])(?=[A-Za-z]*[0-9]|(?:[a-z]*[A-Z]){8})'
    '[A-Za-z0-9]{20}(?![A-Za-z0-9_])', '<id>', 'g');
  return left(s, n);
end $$;

-- Once, for the reports there are now (kept 30 days) and the alerts made from them (90 days).
update public.app_errors
   set message = _scrub(message, 1000), stack = _scrub(stack, 6000), kind = _scrub(kind, 120), origin = _scrub(origin, 40)
 where (message, stack, kind, origin)
       is distinct from (_scrub(message, 1000), _scrub(stack, 6000), _scrub(kind, 120), _scrub(origin, 40));
update public.ops_alerts
   set detail = detail || jsonb_strip_nulls(jsonb_build_object(
         'message', _scrub(detail ->> 'message', 300), 'kind', _scrub(detail ->> 'kind', 120)))
 where kind = 'app_error';
