-- Datos de ejemplo de dataset/setup-datos.md (mismos valores que el material del curso)
insert into public.comercios (comercio_id, nombre, zona, email_pedidos, activo) values
  ('C-001', 'Almacén Don Beto',        'San Justo',   'donbeto@example.com',       true),
  ('C-002', 'Autoservicio La Esquina', 'Ramos Mejía', 'laesquina@example.com',     true),
  ('C-003', 'Despensa Norte',          'Haedo',       'despensanorte@example.com', true),
  ('C-004', 'Kiosco 24hs Ferrari',     'Merlo',       'ferrari24@example.com',     false)
on conflict (comercio_id) do nothing;

insert into public.stock (producto, categoria, stock_actual, umbral_reposicion, unidad) values
  ('Detergente Ultra 5L',     'Limpieza', 10,  15, 'bidón'),
  ('Lavandina Clasica 1L',    'Limpieza', 120, 40, 'botella'),
  ('Papel Higienico x4',      'Almacén',  60,  20, 'paquete'),
  ('Aceite de Girasol 900ml', 'Almacén',  8,   25, 'botella'),
  ('Yerba Mate 1kg',          'Almacén',  200, 50, 'paquete'),
  ('Esponja Multiuso x3',     'Limpieza', 5,   30, 'pack')
on conflict (producto) do nothing;
