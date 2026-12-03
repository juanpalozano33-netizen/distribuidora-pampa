-- =====================================================================
-- Paso 4: logging estructurado automático y soporte de alertas
-- La historia de cada pedido la escribe la BASE (trigger), no n8n:
-- aunque un workflow falle a mitad de camino, lo que alcanzó a pasar queda registrado.
-- Las observaciones del cliente NO se copian al log (texto libre / posible dato personal).
-- =====================================================================

alter table public.pedidos add column if not exists alertado_en timestamptz;

-- 1) Historia automática de cada pedido
create or replace function public.trg_historia_pedido() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'INSERT' then
    insert into log_eventos (pedido_id, canal, paso, resultado, detalle)
    values (new.pedido_id, new.canal, 'registro', new.estado,
            jsonb_strip_nulls(jsonb_build_object('motivo', new.motivo_rechazo, 'comercio_id', new.comercio_id,
                                                 'producto', new.producto, 'cantidad', new.cantidad)));
    return new;
  end if;
  if new.estado is distinct from old.estado then
    insert into log_eventos (pedido_id, canal, paso, resultado, detalle)
    values (new.pedido_id, new.canal, 'cambio_estado', new.estado,
            jsonb_strip_nulls(jsonb_build_object('desde', old.estado, 'motivo', new.motivo_rechazo, 'nro_remito', new.nro_remito)));
  end if;
  if new.intentos > old.intentos then
    insert into log_eventos (pedido_id, canal, paso, resultado, detalle)
    values (new.pedido_id, new.canal, 'fallo', 'intento_' || new.intentos,
            jsonb_build_object('error', left(coalesce(new.ultimo_error, ''), 300)));
  end if;
  if new.prioridad_ia is distinct from old.prioridad_ia then
    insert into log_eventos (pedido_id, canal, paso, resultado, detalle)
    values (new.pedido_id, new.canal, 'prioridad', new.prioridad_ia,
            jsonb_build_object('revisar', new.revisar_prioridad, 'origen', new.origen_prioridad));
  end if;
  return new;
end $$;

drop trigger if exists pedidos_historia on public.pedidos;
create trigger pedidos_historia after insert or update on public.pedidos
  for each row execute function public.trg_historia_pedido();

-- 2) Los reenvíos duplicados también quedan registrados (no cambian la fila, el trigger no los ve)
create or replace function public.registrar_pedido(
  p_pedido_id text, p_canal text, p_comercio_id text, p_producto text,
  p_cantidad integer, p_observaciones text, p_valido boolean, p_motivo text)
returns table (resultado text, estado_pedido text, motivo text, nro_remito text)
language plpgsql volatile security definer set search_path = public as $$
declare
  v_estado text := case when p_valido then 'recibido' else 'rechazado' end;
  v_motivo text := case when p_valido then null else p_motivo end;
begin
  insert into pedidos (pedido_id, canal, comercio_id, producto, cantidad, observaciones, estado, motivo_rechazo)
  values (p_pedido_id, p_canal, p_comercio_id, p_producto, p_cantidad, p_observaciones, v_estado, v_motivo)
  on conflict (pedido_id) do nothing;

  if found then
    return query select 'nuevo'::text, v_estado, v_motivo, null::text;
  else
    insert into log_eventos (pedido_id, canal, paso, resultado, detalle)
    select p_pedido_id, p_canal, 'registro', 'duplicado_ignorado',
           jsonb_build_object('estado_actual', p.estado, 'canal_original', p.canal)
      from pedidos p where p.pedido_id = p_pedido_id;
    return query select 'duplicado'::text, p.estado, p.motivo_rechazo, p.nro_remito
                 from pedidos p where p.pedido_id = p_pedido_id;
  end if;
end $$;

-- 3) Alertas: se registran siempre; se ENVÍAN solo si no hubo otra igual en los últimos N minutos
create or replace function public.registrar_alerta(
  p_clave text, p_pedido_id text, p_canal text, p_tipo text, p_detalle jsonb, p_execution_id text, p_minutos integer default 15)
returns table (enviar boolean)
language plpgsql volatile security definer set search_path = public as $$
declare v_reciente boolean;
begin
  select exists (select 1 from log_eventos l
                  where l.paso = 'alerta' and l.resultado <> 'agrupada'
                    and l.detalle->>'clave' = p_clave
                    and l.creado_en > now() - make_interval(mins => p_minutos))
    into v_reciente;
  insert into log_eventos (pedido_id, canal, paso, resultado, detalle, execution_id)
  values (p_pedido_id, p_canal, 'alerta', case when v_reciente then 'agrupada' else p_tipo end,
          coalesce(p_detalle, '{}'::jsonb) || jsonb_build_object('clave', p_clave), p_execution_id);
  return query select not v_reciente;
end $$;

-- 4) Pedidos que agotaron los reintentos automáticos y todavía no se avisaron (se marcan al devolverlos)
create or replace function public.pedidos_agotados_sin_alertar(p_max_intentos integer default 5)
returns table (pedido_id text, canal text, estado text, intentos integer, ultimo_error text)
language sql volatile security definer set search_path = public as $$
  update pedidos p set alertado_en = now()
   where p.intentos >= p_max_intentos
     and p.estado not in ('notificado', 'rechazado')
     and p.alertado_en is null
  returning p.pedido_id, p.canal, p.estado, p.intentos, left(coalesce(p.ultimo_error, ''), 200);
$$;

-- 5) Resumen diario para Operaciones
create or replace function public.resumen_diario()
returns table (pedidos_24h integer, notificados_24h integer, rechazados_24h integer, en_curso integer,
               pendientes integer, requieren_atencion text, revisar_prioridad text, stock_bajo text, alertas_24h integer)
language sql stable security definer set search_path = public as $$
  select
    (select count(*) from pedidos where creado_en > now() - interval '24 hours')::integer,
    (select count(*) from pedidos where creado_en > now() - interval '24 hours' and estado = 'notificado')::integer,
    (select count(*) from pedidos where creado_en > now() - interval '24 hours' and estado = 'rechazado')::integer,
    (select count(*) from pedidos where estado in ('recibido', 'confirmado', 'stock_descontado', 'remito_emitido'))::integer,
    (select count(*) from pedidos where estado = 'pendiente_reintento')::integer,
    coalesce((select string_agg(p.pedido_id || ' (' || p.estado || ', ' || p.intentos || ' intentos)', ', ' order by p.creado_en)
                from pedidos p where p.estado not in ('notificado', 'rechazado')
                 and (p.intentos >= 5 or p.actualizado_en < now() - interval '30 minutes')), 'ninguno'),
    coalesce((select string_agg(p.pedido_id, ', ' order by p.creado_en)
                from pedidos p where p.revisar_prioridad and p.creado_en > now() - interval '24 hours'), 'ninguno'),
    coalesce((select string_agg(s.producto || ': ' || s.stock_actual || ' (umbral ' || s.umbral_reposicion || ')', ', ' order by s.producto)
                from stock s where s.stock_actual < s.umbral_reposicion), 'ninguno'),
    (select count(*) from log_eventos where paso = 'alerta' and creado_en > now() - interval '24 hours')::integer;
$$;

-- 6) Historia de un pedido, de punta a punta (para el runbook)
create or replace function public.historia_pedido(p_pedido_id text)
returns table (cuando timestamptz, paso text, resultado text, detalle jsonb, execution_id text)
language sql stable security definer set search_path = public as $$
  select l.creado_en, l.paso, l.resultado, l.detalle, l.execution_id
    from log_eventos l where l.pedido_id = p_pedido_id order by l.creado_en, l.id;
$$;

-- 7) Interruptor de prueba: simular la base caída para la verificación de consultas (solo pruebas)
insert into public.pruebas_fallas (clave, activo, nota) values
  ('base_no_responde', false, 'SOLO PRUEBAS: hace fallar verificar_comercio() y pedidos_para_reprocesar()')
on conflict (clave) do nothing;

create or replace function public.verificar_comercio(p_comercio_id text)
returns table (existe boolean, activo boolean)
language plpgsql stable security definer set search_path = public as $$
begin
  if exists (select 1 from pruebas_fallas f where f.clave = 'base_no_responde' and f.activo) then
    raise exception 'SIMULACION: la base de datos no responde';
  end if;
  return query select true, c.activo from comercios c where c.comercio_id = p_comercio_id;
  if not found then
    return query select false, false;
  end if;
end $$;

drop function if exists public.pedidos_para_reprocesar(integer, integer);
create function public.pedidos_para_reprocesar(p_max_intentos integer default 5, p_minutos_trabado integer default 10)
returns table (pedido_id text, canal text, comercio_id text, producto text, cantidad integer, observaciones text, estado text, intentos integer)
language plpgsql stable security definer set search_path = public as $$
begin
  if exists (select 1 from pruebas_fallas f where f.clave = 'base_no_responde' and f.activo) then
    raise exception 'SIMULACION: la base de datos no responde';
  end if;
  return query
  select p.pedido_id, p.canal, p.comercio_id, p.producto, p.cantidad, p.observaciones, p.estado, p.intentos
    from pedidos p
   where p.intentos < p_max_intentos
     and (p.estado = 'pendiente_reintento'
          or (p.estado in ('recibido', 'confirmado', 'stock_descontado', 'remito_emitido')
              and p.actualizado_en < now() - make_interval(mins => p_minutos_trabado)))
   order by p.creado_en
   limit 50;
end $$;

-- ---------- Permisos ----------
do $$
declare f text;
begin
  foreach f in array array[
    'registrar_pedido(text,text,text,text,integer,text,boolean,text)',
    'registrar_alerta(text,text,text,text,jsonb,text,integer)',
    'pedidos_agotados_sin_alertar(integer)',
    'resumen_diario()',
    'historia_pedido(text)',
    'verificar_comercio(text)',
    'pedidos_para_reprocesar(integer,integer)'
  ] loop
    execute format('revoke execute on function public.%s from public, anon, authenticated', f);
    execute format('grant execute on function public.%s to n8n_pampa', f);
  end loop;
end $$;
revoke execute on function public.trg_historia_pedido() from public, anon, authenticated;
