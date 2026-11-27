-- 옷짝꿍 · 관리자 기능 (주문 취소와 재고 복구)
-- schema.sql 다음에 실행하세요. 여러 번 실행해도 안전합니다.
--
-- ⚠ SQL 편집기에서 Run 을 눌렀을 때 "Potential issue detected / destructive operations"
--   확인 창이 뜨면, 그 창의 Run query 를 눌러야 실제로 실행됩니다.
--   누르지 않으면 아무 일도 일어나지 않고, 성공 메시지도 뜨지 않습니다.
--   (이 파일에는 drop 구문이 없어 보통 그 창이 뜨지 않습니다.)

-- 취소하면 그 주문에 묶여 있던 재고를 전부 창고로 돌려놓습니다.
-- 재고 복구와 상태 변경이 한 덩어리로 처리되므로 중간에 끊겨도 어긋나지 않습니다.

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

-- 입금기한이 지난 미입금 주문을 한꺼번에 취소합니다.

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

-- 손님은 이 두 함수를 호출할 수 없습니다.
revoke all on function public.cancel_order(text)  from public;
revoke all on function public.expire_orders()     from public;
grant execute on function public.cancel_order(text) to authenticated;
grant execute on function public.expire_orders()    to authenticated;
