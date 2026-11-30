-- Read-only inventory: no object paths, names, credentials or payloads.
-- Metadata is not proof that object file bytes are backed up.
begin transaction read only;
select count(*) as bucket_count from storage.buckets;
select count(*) as object_count from storage.objects;
rollback;
