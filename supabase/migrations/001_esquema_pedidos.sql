-- =====================================================================
-- Distribuidora Pampa — esquema de persistencia (refactor, Paso 2)
-- Las reglas críticas viven en la base, no en n8n:
--   * pedido_id es clave primaria            -> no puede haber duplicados (F-03)
--   * stock_actual >= 0 (CHECK)               -> no puede haber stock negativo (F-07)
--   * descuento atómico con condición         -> dos pedidos no se pisan (F-14)
--   * cada función revisa el estado antes de actuar -> reprocesar es seguro
-- =====================================================================

-- ---------- Tablas ----------
create table if not exists public.comercios (
  comercio_id    text primary key,
  nombre         text not null,
  zona           text,
  email_pedidos  text,
  activo         boolean not null default true,
  ultimo_pedido  timestamptz
);

create table if not exists public.stock (
  producto           text primary key,
  categoria          text,
  stock_actual       integer not null check (stock_actual >= 0),
  umbral_reposicion  integer not null default 0 check (umbral_reposicion >= 0),
  unidad             text,
  actualizado_en     timestamptz not null default now()
);

create table if not exists public.pedidos (
  pedido_id       text primary key check (length(pedido_id) between 1 and 64),
  canal           text not null check (canal in ('web', 'ventas')),
  comercio_id     text,
  producto        text,
  cantidad        integer,
  observaciones   text,
  estado          text not null check (estado in (
                    'recibido', 'confirmado', 'stock_descontado', 'remito_emitido',
                    'notificado', 'rechazado', 'pendiente_reintento')),
  motivo_rechazo  text,
  prioridad_ia    text,
  nro_remito      text,
  intentos        integer not null default 0,
  ultimo_error    text,
  creado_en       timestamptz not null default now(),
  actualizado_en  timestamptz not null default now()
);
create index if not exists pedidos_estado_idx on public.pedidos (estado, actualizado_en);

create table if not exists public.log_eventos (
  id            bigint generated always as identity primary key,
  pedido_id     text,
  canal         text,
  paso          text not null,
  resultado     text not null,
  detalle       jsonb,
  execution_id  text,
  creado_en     timestamptz not null default now()
);
create index if not exists log_eventos_pedido_idx on public.log_eventos (pedido_id, creado_en);

-- Interruptores para simular fallas en pruebas (todos apagados en operación normal)
create table if not exists public.pruebas_fallas (
  clave   text primary key,
  activo  boolean not null default false,
  nota    text
);
insert into public.pruebas_fallas (clave, activo, nota) values
  ('stock_no_responde', false, 'SOLO PRUEBAS: hace fallar consultar_stock() para simular la fuente caída')
on conflict (clave) do nothing;

-- Nadie accede a las tablas por la API pública: RLS activo y sin políticas.
alter table public.comercios      enable row level security;
alter table public.stock          enable row level security;
alter table public.pedidos        enable row level security;
alter table public.log_eventos    enable row level security;
alter table public.pruebas_fallas enable row level security;

-- ---------- Funciones (una por paso del proceso) ----------

-- Lectura: ¿el comercio existe y está activo?
create or replace function public.verificar_comercio(p_comercio_id text)
returns table (existe boolean, activo boolean)
language plpgsql stable security definer set search_path = public as $$
begin
  return query select true, c.activo from comercios c where c.comercio_id = p_comercio_id;
  if not found then
    return query select false, false;
  end if;
end $$;

-- Idempotencia: registra el pedido UNA sola vez. Si ya existe devuelve 'duplicado' y su estado actual.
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
    return query select 'duplicado'::text, p.estado, p.motivo_rechazo, p.nro_remito
                 from pedidos p where p.pedido_id = p_pedido_id;
  end if;
end $$;

-- Fuente de stock (la que puede "no responder"): solo lectura.
create or replace function public.consultar_stock(p_producto text)
returns table (existe boolean, producto text, stock_actual integer, umbral_reposicion integer)
language plpgsql stable security definer set search_path = public as $$
begin
  if exists (select 1 from pruebas_fallas f where f.clave = 'stock_no_responde' and f.activo) then
    raise exception 'SIMULACION: la fuente de stock no responde';
  end if;
  return query select true, s.producto, s.stock_actual, s.umbral_reposicion
               from stock s where lower(s.producto) = lower(btrim(p_producto));
  if not found then
    return query select false, null::text, null::integer, null::integer;
  end if;
end $$;

-- Paso CONFIRMAR: decide con el stock real. No descuenta nada.
create or replace function public.confirmar_pedido(p_pedido_id text)
returns table (continuar boolean, estado_pedido text, motivo text)
language plpgsql volatile security definer set search_path = public as $$
declare
  v_p pedidos%rowtype;
  v_s stock%rowtype;
begin
  select * into v_p from pedidos where pedido_id = p_pedido_id for update;
  if not found then
    return query select false, null::text, 'pedido_inexistente'::text; return;
  end if;
  if v_p.estado in ('confirmado', 'stock_descontado', 'remito_emitido', 'notificado') then
    return query select true, v_p.estado, 'ya_confirmado'::text; return;      -- reproceso: no repite
  end if;
  if v_p.estado = 'rechazado' then
    return query select false, v_p.estado, v_p.motivo_rechazo; return;
  end if;

  select * into v_s from stock where lower(producto) = lower(btrim(v_p.producto));
  if not found then
    update pedidos set estado = 'rechazado', motivo_rechazo = 'producto_inexistente', actualizado_en = now()
     where pedido_id = p_pedido_id;
    return query select false, 'rechazado'::text, 'producto_inexistente'::text; return;
  end if;
  if v_s.stock_actual < v_p.cantidad then
    update pedidos set estado = 'rechazado', motivo_rechazo = 'stock_insuficiente', actualizado_en = now()
     where pedido_id = p_pedido_id;
    return query select false, 'rechazado'::text, 'stock_insuficiente'::text; return;
  end if;

  update pedidos set estado = 'confirmado', producto = v_s.producto, actualizado_en = now()
   where pedido_id = p_pedido_id;
  return query select true, 'confirmado'::text, null::text;
end $$;

-- Paso DESCONTAR: solo si el pedido está confirmado. Atómico y condicionado (nunca deja negativo).
create or replace function public.descontar_stock(p_pedido_id text)
returns table (continuar boolean, estado_pedido text, motivo text, stock_restante integer, bajo_umbral boolean)
language plpgsql volatile security definer set search_path = public as $$
declare
  v_p pedidos%rowtype;
  v_rest integer;
  v_bajo boolean;
begin
  select * into v_p from pedidos where pedido_id = p_pedido_id for update;
  if not found then
    return query select false, null::text, 'pedido_inexistente'::text, null::integer, null::boolean; return;
  end if;
  if v_p.estado in ('stock_descontado', 'remito_emitido', 'notificado') then
    return query select true, v_p.estado, 'ya_descontado'::text, null::integer, null::boolean; return;
  end if;
  if v_p.estado <> 'confirmado' then
    return query select false, v_p.estado, 'estado_no_confirmado'::text, null::integer, null::boolean; return;
  end if;

  update stock s
     set stock_actual = s.stock_actual - v_p.cantidad, actualizado_en = now()
   where s.producto = v_p.producto and s.stock_actual >= v_p.cantidad
  returning s.stock_actual, s.stock_actual < s.umbral_reposicion into v_rest, v_bajo;

  if not found then   -- otro pedido se llevó el stock entre confirmar y descontar
    update pedidos set estado = 'rechazado', motivo_rechazo = 'stock_insuficiente_al_descontar', actualizado_en = now()
     where pedido_id = p_pedido_id;
    return query select false, 'rechazado'::text, 'stock_insuficiente_al_descontar'::text, null::integer, null::boolean; return;
  end if;

  update pedidos  set estado = 'stock_descontado', actualizado_en = now() where pedido_id = p_pedido_id;
  update comercios set ultimo_pedido = now() where comercio_id = v_p.comercio_id;
  return query select true, 'stock_descontado'::text, null::text, v_rest, v_bajo;
end $$;

-- ¿Hay que pedir remito? (evita emitir dos remitos para el mismo pedido)
create or replace function public.estado_pedido(p_pedido_id text)
returns table (estado text, nro_remito text, comercio_id text, producto text, cantidad integer, canal text, intentos integer)
language sql stable security definer set search_path = public as $$
  select p.estado, p.nro_remito, p.comercio_id, p.producto, p.cantidad, p.canal, p.intentos
    from pedidos p where p.pedido_id = p_pedido_id;
$$;

create or replace function public.registrar_remito(p_pedido_id text, p_nro_remito text)
returns table (continuar boolean, estado_pedido text, remito text)
language plpgsql volatile security definer set search_path = public as $$
declare v_p pedidos%rowtype;
begin
  select * into v_p from pedidos where pedido_id = p_pedido_id for update;
  if v_p.estado in ('remito_emitido', 'notificado') then
    return query select true, v_p.estado, v_p.nro_remito; return;
  end if;
  if v_p.estado <> 'stock_descontado' or coalesce(btrim(p_nro_remito), '') = '' then
    return query select false, v_p.estado, v_p.nro_remito; return;
  end if;
  update pedidos set estado = 'remito_emitido', nro_remito = p_nro_remito, actualizado_en = now()
   where pedido_id = p_pedido_id;
  return query select true, 'remito_emitido'::text, p_nro_remito;
end $$;

create or replace function public.marcar_notificado(p_pedido_id text)
returns table (continuar boolean, estado_pedido text)
language plpgsql volatile security definer set search_path = public as $$
declare v_estado text;
begin
  update pedidos set estado = 'notificado', actualizado_en = now()
   where pedido_id = p_pedido_id and estado = 'remito_emitido'
  returning estado into v_estado;
  if found then
    return query select true, v_estado; return;
  end if;
  return query select (p.estado = 'notificado'), p.estado from pedidos p where p.pedido_id = p_pedido_id;
end $$;

-- Un paso falló: se anota el error. Si todavía no se confirmó, queda en cola de reintento.
create or replace function public.registrar_fallo(p_pedido_id text, p_paso text, p_error text)
returns table (estado_pedido text, n_intentos integer)
language plpgsql volatile security definer set search_path = public as $$
begin
  return query
  with u as (
    update pedidos p
       set estado = case when p.estado = 'recibido' then 'pendiente_reintento' else p.estado end,
           intentos = p.intentos + 1,
           ultimo_error = left(p_paso || ': ' || coalesce(p_error, ''), 500),
           actualizado_en = now()
     where p.pedido_id = p_pedido_id
    returning p.estado, p.intentos)
  select u.estado, u.intentos from u;
end $$;

-- Cola de reproceso: pendientes + pedidos trabados a mitad de camino.
create or replace function public.pedidos_para_reprocesar(p_max_intentos integer default 5, p_minutos_trabado integer default 10)
returns table (pedido_id text, canal text, estado text, intentos integer)
language sql stable security definer set search_path = public as $$
  select p.pedido_id, p.canal, p.estado, p.intentos
    from pedidos p
   where p.intentos < p_max_intentos
     and (p.estado = 'pendiente_reintento'
          or (p.estado in ('recibido', 'confirmado', 'stock_descontado', 'remito_emitido')
              and p.actualizado_en < now() - make_interval(mins => p_minutos_trabado)))
   order by p.creado_en
   limit 50;
$$;

-- Log estructurado (se usa desde el Paso 4).
create or replace function public.registrar_evento(
  p_pedido_id text, p_canal text, p_paso text, p_resultado text, p_detalle jsonb, p_execution_id text)
returns void
language sql volatile security definer set search_path = public as $$
  insert into log_eventos (pedido_id, canal, paso, resultado, detalle, execution_id)
  values (p_pedido_id, p_canal, p_paso, p_resultado, p_detalle, p_execution_id);
$$;

-- ---------- Rol de mínimo privilegio para n8n ----------
-- Puede EJECUTAR estas funciones y nada más: no lee ni escribe tablas directamente.
-- La contraseña la define el responsable del sistema (no queda en este archivo).
do $$
begin
  if not exists (select 1 from pg_roles where rolname = 'n8n_pampa') then
    create role n8n_pampa login noinherit;
  end if;
end $$;

grant usage on schema public to n8n_pampa;
revoke all on all tables in schema public from n8n_pampa;

do $$
declare f text;
begin
  foreach f in array array[
    'verificar_comercio(text)',
    'registrar_pedido(text,text,text,text,integer,text,boolean,text)',
    'consultar_stock(text)',
    'confirmar_pedido(text)',
    'descontar_stock(text)',
    'estado_pedido(text)',
    'registrar_remito(text,text)',
    'marcar_notificado(text)',
    'registrar_fallo(text,text,text)',
    'pedidos_para_reprocesar(integer,integer)',
    'registrar_evento(text,text,text,text,jsonb,text)'
  ] loop
    execute format('revoke execute on function public.%s from public, anon, authenticated', f);
    execute format('grant execute on function public.%s to n8n_pampa', f);
  end loop;
end $$;
