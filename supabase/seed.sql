-- 옷짝꿍 · 처음 상품 넣기
-- schema.sql 을 먼저 실행한 뒤, SQL Editor 에 붙여넣고 Run 하세요.
-- 지금 페이지에 보이는 샘플 상품 8개와 같은 값입니다. 실제 상품으로 바꾸시려면
-- 아래 값을 고치거나, 그냥 실행한 뒤 사이트의 관리자 화면에서 고치셔도 됩니다.

insert into public.products (id, no, name, price, kind, color, cname) values
  ('p1', 1, '크롭 라운드 반팔티',      19000, 'top',   '#f1ede4', '아이보리'),
  ('p2', 2, '울 블렌드 브이넥 니트',   39000, 'knit',  '#c9a27a', '카멜'),
  ('p3', 3, '핀턱 와이드 슬랙스',      34000, 'pants', '#3b3f4a', '차콜'),
  ('p4', 4, '하프 울 코트',            89000, 'outer', '#7d5a44', '브라운'),
  ('p5', 5, '플리츠 롱스커트',         32000, 'skirt', '#2f5a44', '딥그린'),
  ('p6', 6, '셔링 플라워 원피스',      46000, 'dress', '#d96b7b', '로즈'),
  ('p7', 7, '오버핏 스트라이프 티',    22000, 'top',   '#9db4d8', '스카이'),
  ('p8', 8, '케이블 가디건',           42000, 'knit',  '#e6d6c0', '오트밀')
on conflict (id) do nothing;

insert into public.variants (product_id, size, stock) values
  ('p1','S',4), ('p1','M',6), ('p1','L',2),
  ('p2','FREE',6),
  ('p3','S',3), ('p3','M',0), ('p3','L',5),
  ('p4','FREE',2),
  ('p5','FREE',4),
  ('p6','S',1), ('p6','M',3),
  ('p7','FREE',0),
  ('p8','S',2), ('p8','M',4), ('p8','L',3)
on conflict (product_id, size) do nothing;

-- 배송비와 입금 계좌
update public.config
   set ship = 4000,
       free = 100000,
       hours = 24,
       bank = '국민은행 000000-00-000000 · 예금주 옷짝꿍'
 where id;
