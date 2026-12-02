-- Paso 3: prioridad de IA validada en la base y marca de "revisar a mano"
alter table public.pedidos add column if not exists revisar_prioridad boolean not null default false;
alter table public.pedidos add column if not exists origen_prioridad text;
alter table public.pedidos drop constraint if exists pedidos_prioridad_ia_check;
alter table public.pedidos add constraint pedidos_prioridad_ia_check check (prioridad_ia is null or prioridad_ia in ('alta','media','baja'));

create or replace function public.guardar_prioridad(p_pedido_id text, p_prioridad text, p_revisar boolean, p_origen text)
returns table (pedido_id text, prioridad text, revisar boolean)
language plpgsql volatile security definer set search_path = public as $$
declare v_prio text := case when p_prioridad in ('alta','media','baja') then p_prioridad else 'media' end;
        v_rev boolean := coalesce(p_revisar, false) or (p_prioridad is null or p_prioridad not in ('alta','media','baja'));
begin
  return query
  with u as (
    update pedidos p set prioridad_ia = v_prio, revisar_prioridad = v_rev, origen_prioridad = left(p_origen, 40), actualizado_en = p.actualizado_en
     where p.pedido_id = p_pedido_id
    returning p.pedido_id, p.prioridad_ia, p.revisar_prioridad)
  select u.pedido_id, u.prioridad_ia, u.revisar_prioridad from u;
end $$;

drop function if exists public.estado_pedido(text);
create function public.estado_pedido(p_pedido_id text)
returns table (estado text, nro_remito text, comercio_id text, producto text, cantidad integer, canal text, intentos integer, prioridad_ia text, revisar_prioridad boolean)
language sql stable security definer set search_path = public as $$
  select p.estado, p.nro_remito, p.comercio_id, p.producto, p.cantidad, p.canal, p.intentos, p.prioridad_ia, p.revisar_prioridad
    from pedidos p where p.pedido_id = p_pedido_id;
$$;

revoke execute on function public.guardar_prioridad(text,text,boolean,text) from public, anon, authenticated;
grant execute on function public.guardar_prioridad(text,text,boolean,text) to n8n_pampa;
revoke execute on function public.estado_pedido(text) from public, anon, authenticated;
grant execute on function public.estado_pedido(text) to n8n_pampa;
