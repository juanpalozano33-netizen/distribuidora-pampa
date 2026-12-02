-- La cola de reproceso devuelve los datos completos del pedido para poder retomarlo
drop function if exists public.pedidos_para_reprocesar(integer, integer);
create function public.pedidos_para_reprocesar(p_max_intentos integer default 5, p_minutos_trabado integer default 10)
returns table (pedido_id text, canal text, comercio_id text, producto text, cantidad integer, observaciones text, estado text, intentos integer)
language sql stable security definer set search_path = public as $$
  select p.pedido_id, p.canal, p.comercio_id, p.producto, p.cantidad, p.observaciones, p.estado, p.intentos
    from pedidos p
   where p.intentos < p_max_intentos
     and (p.estado = 'pendiente_reintento'
          or (p.estado in ('recibido', 'confirmado', 'stock_descontado', 'remito_emitido')
              and p.actualizado_en < now() - make_interval(mins => p_minutos_trabado)))
   order by p.creado_en
   limit 50;
$$;
revoke execute on function public.pedidos_para_reprocesar(integer, integer) from public, anon, authenticated;
grant execute on function public.pedidos_para_reprocesar(integer, integer) to n8n_pampa;
