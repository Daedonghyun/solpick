-- 옷짝꿍 · 관리자 기능과 사진 저장소
-- schema.sql, seed.sql 다음에 실행하세요. 여러 번 실행해도 안전합니다.

-- ───────────────────────── 주문 취소 (재고 복구) ─────────────────────────
-- 취소하면 그 주문에 묶여 있던 재고를 전부 창고로 돌려놓습니다.
-- 재고 복구와 상태 변경이 한 덩어리로 처리되므로, 중간에 끊겨도 어긋나지 않습니다.

create or replace function public.cancel_order(p_id text)
returns void
language plpgsql
security definer
set search_path = public
as $fn$
declare
  v_status text;
begin
  if auth.uid() is null then
    raise exception '관리자만 주문을 취소할 수 있어요';
  end if;

  select status into v_status from public.orders where id = p_id for update;
  if not found then
    raise exception '주문을 찾지 못했어요';
  end if;
  if v_status = '취소' then
    return;   -- 이미 취소된 주문. 재고를 두 번 돌려놓지 않습니다.
  end if;

  update public.variants v
     set stock = v.stock + l.qty
    from public.order_lines l
   where l.order_id = p_id
     and v.product_id = l.product_id
     and v.size = l.size;

  update public.orders set status = '취소' where id = p_id;
end;
$fn$;

-- ───────────────────────── 기한 지난 미입금 주문 일괄 취소 ─────────────────────────

create or replace function public.expire_orders()
returns int
language plpgsql
security definer
set search_path = public
as $fn$
declare
  v_id text;
  v_n  int := 0;
begin
  if auth.uid() is null then
    raise exception '관리자만 할 수 있어요';
  end if;

  for v_id in
    select id from public.orders
     where status = '입금대기' and due < now()
     order by created_at
  loop
    perform public.cancel_order(v_id);
    v_n := v_n + 1;
  end loop;

  return v_n;
end;
$fn$;

revoke all on function public.cancel_order(text)  from public;
revoke all on function public.expire_orders()     from public;
grant execute on function public.cancel_order(text) to authenticated;
grant execute on function public.expire_orders()    to authenticated;

-- ───────────────────────── 상품 사진 저장소 ─────────────────────────
-- 지금은 사진이 방문자 브라우저에만 있어서 손님마다 다르게 보이고 용량도 금방 찹니다.
-- 여기에 올리면 모든 손님에게 똑같이 보입니다. 읽기는 누구나, 올리고 지우기는 관리자만.

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('product-photos', 'product-photos', true, 3000000,
        array['image/jpeg','image/png','image/webp'])
on conflict (id) do update
   set public = true,
       file_size_limit = 3000000,
       allowed_mime_types = array['image/jpeg','image/png','image/webp'];

drop policy if exists photos_read   on storage.objects;
drop policy if exists photos_write  on storage.objects;
drop policy if exists photos_update on storage.objects;
drop policy if exists photos_delete on storage.objects;

create policy photos_read on storage.objects
  for select to anon, authenticated
  using (bucket_id = 'product-photos');

create policy photos_write on storage.objects
  for insert to authenticated
  with check (bucket_id = 'product-photos');

create policy photos_update on storage.objects
  for update to authenticated
  using (bucket_id = 'product-photos')
  with check (bucket_id = 'product-photos');

create policy photos_delete on storage.objects
  for delete to authenticated
  using (bucket_id = 'product-photos');
