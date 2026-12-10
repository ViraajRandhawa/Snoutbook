-- Signed-out people can look, not touch (ADR-0051). dogs, dog_photos and breeds are read by
-- anon already; this adds what the map, a dog's comments and the pack board need, each
-- narrowed to what belongs to a visible dog or is on the board. Nothing here writes.

grant select on public.map_pins, public.comments, public.scores, public.dog_scores to anon;

create policy pins_read_anon on public.map_pins for select to anon using (public.dog_visible(dog_id));
create policy comments_read_anon on public.comments for select to anon using (public.dog_visible(dog_id));
create policy scores_read_anon on public.scores for select to anon using (points > 0);
create policy dog_scores_read_anon on public.dog_scores for select to anon using (public.dog_visible(dog_id));

-- "Registered by …": the name only, and only of somebody with a dog anyone can see.
grant select (id, display_name) on public.profiles to anon;
create policy profiles_read_anon on public.profiles for select to anon
  using (exists (select 1 from public.dogs d where d.registered_by = profiles.id and d.status = 'active'));
