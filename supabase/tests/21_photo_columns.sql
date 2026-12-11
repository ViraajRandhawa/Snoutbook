-- H1: photo embeddings, model ids and quality scores stay with the AI service.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select plan(6);

select ok(not has_column_privilege('anon', 'public.dog_photos', 'embedding', 'select'), 'anon: no embedding');
select ok(not has_column_privilege('authenticated', 'public.dog_photos', 'embedding', 'select'),
  'signed in: no embedding');
select ok(not has_column_privilege('authenticated', 'public.dog_photos', 'embedding_model_id', 'select'),
  'signed in: no model id');
select ok(not has_column_privilege('authenticated', 'public.dog_photos', 'quality', 'select'),
  'signed in: no quality');

set local role anon;
select lives_ok($$select id, type, uploaded_by, storage_path, created_at, crop from dog_photos$$,
  'the app''s photo read works');
select throws_ok($$select * from dog_photos$$, '42501', null, 'select * no longer reads the hidden columns');

select * from finish();
rollback;
