-- Local preparation only. No approved document, acceptance or permission grant is seeded.
begin;
create table public.legal_terms_versions (
  version text primary key check (length(version) between 1 and 100),
  content_text text not null check (length(content_text)>0),
  content_sha256 text not null check (content_sha256 ~ '^[0-9a-f]{64}$'),
  approved_at timestamptz,
  effective_at timestamptz,
  is_current boolean not null default false,
  check (not is_current or (approved_at is not null and effective_at is not null))
);
create unique index legal_terms_one_current on public.legal_terms_versions(is_current) where is_current;
create table public.legal_privacy_versions (like public.legal_terms_versions including defaults including constraints);
alter table public.legal_privacy_versions add primary key(version);
create unique index legal_privacy_one_current on public.legal_privacy_versions(is_current) where is_current;
alter table public.legal_privacy_versions enable row level security;
alter table public.legal_privacy_versions force row level security;
revoke all on public.legal_privacy_versions from public,anon,authenticated,service_role;
grant select on public.legal_privacy_versions to authenticated;
create policy legal_privacy_approved_read on public.legal_privacy_versions for select to authenticated using (approved_at is not null and effective_at<=now());
create table public.legal_terms_acceptances (
  user_id uuid not null references auth.users(id) on delete restrict,
  version text not null references public.legal_terms_versions(version) on delete restrict,
  content_sha256 text not null check (content_sha256 ~ '^[0-9a-f]{64}$'),
  accepted_at timestamptz not null default clock_timestamp(),
  primary key(user_id,version)
);
alter table public.legal_terms_versions enable row level security;
alter table public.legal_terms_versions force row level security;
alter table public.legal_terms_acceptances enable row level security;
alter table public.legal_terms_acceptances force row level security;
revoke all on public.legal_terms_versions, public.legal_terms_acceptances from public,anon,authenticated,service_role;
grant select on public.legal_terms_versions, public.legal_terms_acceptances to authenticated;
create policy legal_terms_approved_read on public.legal_terms_versions for select to authenticated using (approved_at is not null and effective_at<=now());
create policy legal_terms_own_acceptances on public.legal_terms_acceptances for select to authenticated using (user_id=auth.uid());
create function app_private.guard_legal_evidence() returns trigger language plpgsql set search_path='' as $$
begin
  if tg_table_name='legal_terms_acceptances' then raise exception 'Acceptance evidence is immutable' using errcode='23514'; end if;
  if tg_op<>'INSERT' and old.approved_at is not null and (tg_op='DELETE' or new.version is distinct from old.version or new.content_text is distinct from old.content_text or new.approved_at is distinct from old.approved_at or new.effective_at is distinct from old.effective_at) then
    raise exception 'Approved legal text is immutable; create a new version' using errcode='23514';
  end if;
  if tg_op='DELETE' then return old; end if;
  new.content_sha256:=encode(sha256(convert_to(new.content_text,'UTF8')),'hex');
  return new;
end $$;
create trigger legal_terms_version_immutable before insert or update or delete on public.legal_terms_versions for each row execute function app_private.guard_legal_evidence();
create trigger legal_privacy_version_immutable before insert or update or delete on public.legal_privacy_versions for each row execute function app_private.guard_legal_evidence();
create trigger legal_acceptance_immutable before update or delete on public.legal_terms_acceptances for each row execute function app_private.guard_legal_evidence();
create function public.accept_current_terms(p_version text,p_content_sha256 text)
returns timestamptz language plpgsql security definer set search_path='' set row_security=off as $$
declare actor uuid:=auth.uid(); document public.legal_terms_versions%rowtype; recorded_at timestamptz;
begin
  if coalesce(auth.role(),'')<>'authenticated' or actor is null then raise exception 'Authenticated session required' using errcode='42501'; end if;
  select * into document from public.legal_terms_versions where version=p_version for share;
  if not found or not document.is_current or document.approved_at is null or document.effective_at>clock_timestamp() or p_content_sha256 is distinct from document.content_sha256 then
    raise exception 'Approved current document and matching hash required' using errcode='22023';
  end if;
  insert into public.legal_terms_acceptances(user_id,version,content_sha256) values(actor,document.version,document.content_sha256) on conflict(user_id,version) do nothing;
  select accepted_at into recorded_at from public.legal_terms_acceptances where user_id=actor and version=document.version;
  return recorded_at;
end $$;
alter function public.accept_current_terms(text,text) owner to postgres;
revoke all on function app_private.guard_legal_evidence() from public,anon,authenticated,service_role;
revoke all on function public.accept_current_terms(text,text) from public,anon,authenticated,service_role;
grant execute on function public.accept_current_terms(text,text) to authenticated;
commit;
