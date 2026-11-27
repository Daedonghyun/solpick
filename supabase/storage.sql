-- 옷짝꿍 · 상품 사진 저장소 권한
--
-- 버킷은 SQL 로 만들지 마세요. storage.buckets / storage.objects 는 postgres 계정 소유가
-- 아니어서 거부될 수 있고, SQL 편집기는 전체를 한 트랜잭션으로 돌리기 때문에 그때
-- 앞의 멀쩡한 구문까지 함께 취소됩니다.
--
-- 버킷은 대시보드에서 만듭니다:
--   Storage → Files → New bucket
--   - Bucket name: product-photos
--   - Public bucket: 켜기   (손님이 사진을 봐야 하므로)
--   - 나머지는 그대로
--
-- 그다음 이 파일을 SQL Editor 에 붙여넣고 Run 하세요.
-- 여러 번 실행하려면 아래 drop 주석을 참고하세요.

-- 읽기: 누구나. 공개 버킷이라 사진 자체는 URL 로 보이지만,
-- 업로드할 때 기존 파일 존재 확인에도 이 권한이 필요합니다. 이게 없으면
-- 관리자 업로드가 "new row violates row-level security policy" 로 거부됩니다.
create policy photos_read on storage.objects
  for select to anon, authenticated
  using (bucket_id = 'product-photos');

-- 올리고 바꾸고 지우기: 로그인한 관리자만.
create policy photos_insert on storage.objects
  for insert to authenticated
  with check (bucket_id = 'product-photos');

create policy photos_update on storage.objects
  for update to authenticated
  using (bucket_id = 'product-photos')
  with check (bucket_id = 'product-photos');

create policy photos_delete on storage.objects
  for delete to authenticated
  using (bucket_id = 'product-photos');

-- 다시 실행해야 한다면 아래 네 줄을 먼저 따로 돌리세요.
-- drop 구문이라 "destructive operations" 확인 창이 뜨는데,
-- 그 창의 Run query 를 눌러야 실제로 실행됩니다.
--
--   drop policy if exists photos_read   on storage.objects;
--   drop policy if exists photos_insert on storage.objects;
--   drop policy if exists photos_update on storage.objects;
--   drop policy if exists photos_delete on storage.objects;
