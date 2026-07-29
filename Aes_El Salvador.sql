-- AES EL SALVADOR - SOLUCIONES DE ENERGÍA SOLAR
-- Arquitectura de Datos en Entornos Digitales - Laboratorio Semana 2
-- Sistema de Gestión de Ventas e Inventario para AES El Salvador
-- Universidad Dr. José Matías Delgado

-- ============================================================================
-- 0. LIMPIEZA (opcional, útil para re-ejecutar el script en desarrollo)
-- ============================================================================
DROP SCHEMA IF EXISTS facturacion CASCADE;
DROP SCHEMA IF EXISTS ventas CASCADE;
DROP SCHEMA IF EXISTS inventario CASCADE;
DROP SCHEMA IF EXISTS catalogos CASCADE;
DROP SCHEMA IF EXISTS usuarios CASCADE;

-- ============================================================================
-- 1. CREACIÓN DE ESQUEMAS
-- ============================================================================
CREATE SCHEMA usuarios;
CREATE SCHEMA catalogos;
CREATE SCHEMA inventario;
CREATE SCHEMA ventas;
CREATE SCHEMA facturacion;

-- Extensión para generar UUID (código de generación del DTE)
CREATE EXTENSION IF NOT EXISTS "pgcrypto";

-- ============================================================================
-- 2. ESQUEMA: usuarios
-- ============================================================================

-- Usuarios internos de la plataforma (administradores, operadores de bodega,
-- soporte). Se usan para el historial auditable de cambios de estado del
-- pedido ("... con fecha, hora y usuario responsable de cada cambio").
CREATE TABLE usuarios.usuario (
    usuario_id      SERIAL PRIMARY KEY,
    nombre          VARCHAR(100) NOT NULL,
    correo          VARCHAR(150) NOT NULL UNIQUE,
    contrasena_hash VARCHAR(255) NOT NULL,
    rol             VARCHAR(30)  NOT NULL
                     CHECK (rol IN ('ADMIN', 'OPERADOR_BODEGA', 'SOPORTE', 'FACTURACION')),
    activo          BOOLEAN NOT NULL DEFAULT TRUE,
    fecha_creacion  TIMESTAMP NOT NULL DEFAULT NOW()
);

-- ============================================================================
-- 3. ESQUEMA: catalogos
-- ============================================================================

-- Comercios locales registrados en El Salvador (los "sellers" del
-- marketplace). Un comercio puede registrar muchos productos.
CREATE TABLE catalogos.comercio (
    comercio_id     SERIAL PRIMARY KEY,
    nombre_comercial VARCHAR(150) NOT NULL,
    nit             VARCHAR(17) NOT NULL UNIQUE, -- formato 0000-000000-000-0
    nrc             VARCHAR(20) NOT NULL,
    giro_comercial  VARCHAR(150) NOT NULL,
    correo_contacto VARCHAR(150) NOT NULL,
    telefono        VARCHAR(20),
    direccion       VARCHAR(255),
    activo          BOOLEAN NOT NULL DEFAULT TRUE,
    fecha_registro  TIMESTAMP NOT NULL DEFAULT NOW()
);

CREATE TABLE catalogos.categoria (
    categoria_id    SERIAL PRIMARY KEY,
    nombre          VARCHAR(100) NOT NULL UNIQUE,
    descripcion     VARCHAR(255),
    categoria_padre_id INT REFERENCES catalogos.categoria(categoria_id)
                        ON DELETE SET NULL -- permite subcategorías (opcional)
);

CREATE TABLE catalogos.producto (
    producto_id     SERIAL PRIMARY KEY,
    comercio_id     INT NOT NULL REFERENCES catalogos.comercio(comercio_id) ON DELETE RESTRICT,
    categoria_id    INT NOT NULL REFERENCES catalogos.categoria(categoria_id) ON DELETE RESTRICT,
    nombre          VARCHAR(150) NOT NULL,
    descripcion     TEXT,
    sku             VARCHAR(50) NOT NULL UNIQUE,
    precio_actual   NUMERIC(12,2) NOT NULL CHECK (precio_actual >= 0),
    activo          BOOLEAN NOT NULL DEFAULT TRUE,
    fecha_creacion  TIMESTAMP NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_producto_comercio  ON catalogos.producto(comercio_id);
CREATE INDEX idx_producto_categoria ON catalogos.producto(categoria_id);

-- ============================================================================
-- 4. ESQUEMA: inventario
-- ============================================================================

CREATE TABLE inventario.bodega (
    bodega_id       SERIAL PRIMARY KEY,
    nombre          VARCHAR(100) NOT NULL,
    departamento    VARCHAR(60)  NOT NULL,
    direccion       VARCHAR(255) NOT NULL,
    activa          BOOLEAN NOT NULL DEFAULT TRUE
);

-- Tabla asociativa N:M entre producto y bodega: guarda el stock exacto
-- de cada producto por cada bodega física, tal como pide el gerente de
-- operaciones para decidir desde dónde despachar.
CREATE TABLE inventario.inventario_bodega (
    producto_id     INT NOT NULL REFERENCES catalogos.producto(producto_id) ON DELETE CASCADE,
    bodega_id       INT NOT NULL REFERENCES inventario.bodega(bodega_id) ON DELETE CASCADE,
    cantidad_disponible INT NOT NULL DEFAULT 0 CHECK (cantidad_disponible >= 0),
    cantidad_reservada  INT NOT NULL DEFAULT 0 CHECK (cantidad_reservada >= 0),
    ultima_actualizacion TIMESTAMP NOT NULL DEFAULT NOW(),
    PRIMARY KEY (producto_id, bodega_id)
);

-- ============================================================================
-- 5. ESQUEMA: ventas
-- ============================================================================

-- Tabla base de "cliente". tipo_cliente distingue Persona Natural (DUI,
-- comprobante FCF) de Empresa (que además tendrá fila en empresa_perfil
-- con NRC/NIT/Giro para poder emitir CCF).
CREATE TABLE ventas.cliente (
    cliente_id      SERIAL PRIMARY KEY,
    tipo_cliente    VARCHAR(15) NOT NULL CHECK (tipo_cliente IN ('NATURAL', 'EMPRESA')),
    nombre_completo VARCHAR(150) NOT NULL,
    correo          VARCHAR(150) NOT NULL UNIQUE,
    telefono        VARCHAR(20),
    dui             VARCHAR(10) UNIQUE, -- obligatorio solo si tipo_cliente = 'NATURAL'
    direccion       VARCHAR(255),
    fecha_registro  TIMESTAMP NOT NULL DEFAULT NOW(),
    CONSTRAINT chk_dui_natural CHECK (
        (tipo_cliente = 'NATURAL' AND dui IS NOT NULL) OR
        (tipo_cliente = 'EMPRESA' AND dui IS NULL)
    )
);

-- Extensión 1:1 de cliente cuando tipo_cliente = 'EMPRESA'. Se separa en
-- una tabla propia para no dejar columnas NULL en cliente y para aislar
-- los datos fiscales que exige el Comprobante de Crédito Fiscal (CCF).
CREATE TABLE ventas.empresa_perfil (
    cliente_id      INT PRIMARY KEY REFERENCES ventas.cliente(cliente_id) ON DELETE CASCADE,
    razon_social    VARCHAR(150) NOT NULL,
    nrc             VARCHAR(20) NOT NULL,
    nit             VARCHAR(17) NOT NULL UNIQUE,
    giro_comercial  VARCHAR(150) NOT NULL
);

CREATE TABLE ventas.cupon (
    cupon_id        SERIAL PRIMARY KEY,
    codigo          VARCHAR(30) NOT NULL UNIQUE,
    tipo_descuento  VARCHAR(12) NOT NULL CHECK (tipo_descuento IN ('MONTO_FIJO', 'PORCENTAJE')),
    valor           NUMERIC(12,2) NOT NULL CHECK (valor > 0),
    monto_minimo_compra NUMERIC(12,2) NOT NULL DEFAULT 0 CHECK (monto_minimo_compra >= 0),
    fecha_inicio    DATE NOT NULL,
    fecha_fin       DATE NOT NULL,
    limite_usos_global INT NOT NULL CHECK (limite_usos_global > 0),
    usos_actuales   INT NOT NULL DEFAULT 0 CHECK (usos_actuales >= 0),
    CONSTRAINT chk_cupon_fechas CHECK (fecha_fin >= fecha_inicio),
    CONSTRAINT chk_cupon_porcentaje CHECK (
        tipo_descuento <> 'PORCENTAJE' OR valor <= 100
    ),
    CONSTRAINT chk_cupon_usos CHECK (usos_actuales <= limite_usos_global)
);

CREATE TABLE ventas.pedido (
    pedido_id       SERIAL PRIMARY KEY,
    cliente_id      INT NOT NULL REFERENCES ventas.cliente(cliente_id) ON DELETE RESTRICT,
    cupon_id        INT REFERENCES ventas.cupon(cupon_id) ON DELETE SET NULL,
    fecha_pedido    TIMESTAMP NOT NULL DEFAULT NOW(),
    estado          VARCHAR(20) NOT NULL DEFAULT 'CREADO'
                     CHECK (estado IN ('CREADO','PAGO_APROBADO','EN_PREPARACION',
                                        'DESPACHADO','ENTREGADO','CANCELADO')),
    subtotal        NUMERIC(12,2) NOT NULL DEFAULT 0 CHECK (subtotal >= 0),
    descuento       NUMERIC(12,2) NOT NULL DEFAULT 0 CHECK (descuento >= 0),
    total           NUMERIC(12,2) NOT NULL DEFAULT 0 CHECK (total >= 0)
);

CREATE INDEX idx_pedido_cliente ON ventas.pedido(cliente_id);
CREATE INDEX idx_pedido_estado  ON ventas.pedido(estado);

-- El carrito puede incluir productos de varios comercios; cada línea guarda
-- el precio unitario EN EL MOMENTO DE LA COMPRA para no depender del precio
-- actual del producto (histórico de precios, ver caso de uso 2).
CREATE TABLE ventas.detalle_pedido (
    detalle_pedido_id SERIAL PRIMARY KEY,
    pedido_id       INT NOT NULL REFERENCES ventas.pedido(pedido_id) ON DELETE CASCADE,
    producto_id     INT NOT NULL REFERENCES catalogos.producto(producto_id) ON DELETE RESTRICT,
    bodega_id       INT REFERENCES inventario.bodega(bodega_id) ON DELETE SET NULL, -- bodega de despacho
    cantidad        INT NOT NULL CHECK (cantidad > 0),
    precio_unitario NUMERIC(12,2) NOT NULL CHECK (precio_unitario >= 0), -- snapshot del precio
    subtotal_linea  NUMERIC(12,2) GENERATED ALWAYS AS (cantidad * precio_unitario) STORED
);

CREATE INDEX idx_detalle_pedido_pedido   ON ventas.detalle_pedido(pedido_id);
CREATE INDEX idx_detalle_pedido_producto ON ventas.detalle_pedido(producto_id);

-- Historial auditable de cambios de estado del pedido.
CREATE TABLE ventas.pedido_historial_estado (
    historial_id    SERIAL PRIMARY KEY,
    pedido_id       INT NOT NULL REFERENCES ventas.pedido(pedido_id) ON DELETE CASCADE,
    estado_anterior VARCHAR(20),
    estado_nuevo    VARCHAR(20) NOT NULL,
    usuario_id      INT REFERENCES usuarios.usuario(usuario_id) ON DELETE SET NULL,
    fecha_cambio    TIMESTAMP NOT NULL DEFAULT NOW(),
    comentario      VARCHAR(255)
);

CREATE INDEX idx_historial_pedido ON ventas.pedido_historial_estado(pedido_id);

CREATE TABLE ventas.pago (
    pago_id         SERIAL PRIMARY KEY,
    pedido_id       INT NOT NULL REFERENCES ventas.pedido(pedido_id) ON DELETE RESTRICT,
    metodo_pago     VARCHAR(20) NOT NULL CHECK (metodo_pago IN ('TARJETA','TRANSFERENCIA','PAYPAL','EFECTIVO')),
    monto           NUMERIC(12,2) NOT NULL CHECK (monto >= 0),
    estado_pago     VARCHAR(15) NOT NULL DEFAULT 'PENDIENTE'
                     CHECK (estado_pago IN ('PENDIENTE','APROBADO','RECHAZADO','REEMBOLSADO')),
    fecha_pago      TIMESTAMP NOT NULL DEFAULT NOW(),
    referencia_transaccion VARCHAR(100)
);

CREATE INDEX idx_pago_pedido ON ventas.pago(pedido_id);

-- ============================================================================
-- 6. ESQUEMA: facturacion
-- ============================================================================

-- Documento Tributario Electrónico (DTE), Ministerio de Hacienda El Salvador.
-- Un DTE se genera por cada pago APROBADO; nunca se recalcula a partir de
-- precios actuales, sino de los montos ya congelados en el pedido/detalle.
CREATE TABLE facturacion.dte_factura (
    dte_id              SERIAL PRIMARY KEY,
    pago_id             INT NOT NULL UNIQUE REFERENCES ventas.pago(pago_id) ON DELETE RESTRICT,
    tipo_dte            VARCHAR(3) NOT NULL CHECK (tipo_dte IN ('FCF','CCF')), -- FCF=Consumidor Final, CCF=Crédito Fiscal
    codigo_generacion   UUID NOT NULL DEFAULT gen_random_uuid(), -- UUID v4, 36 caracteres
    sello_recepcion     VARCHAR(40),                              -- asignado por el MH al procesar
    numero_control       VARCHAR(31) NOT NULL UNIQUE,              -- ej. DTE-01-M001P001-000000000000001
    subtotal            NUMERIC(12,2) NOT NULL CHECK (subtotal >= 0),
    descuento           NUMERIC(12,2) NOT NULL DEFAULT 0 CHECK (descuento >= 0),
    iva                 NUMERIC(12,2) NOT NULL CHECK (iva >= 0),      -- 13%
    retencion_1pct      NUMERIC(12,2) NOT NULL DEFAULT 0 CHECK (retencion_1pct >= 0),
    total                NUMERIC(12,2) NOT NULL CHECK (total >= 0),
    estado_mh            VARCHAR(15) NOT NULL DEFAULT 'PROCESADO'
                          CHECK (estado_mh IN ('PROCESADO','RECHAZADO','INVALIDADO')),
    fecha_emision        TIMESTAMP NOT NULL DEFAULT NOW(),
    CONSTRAINT chk_codigo_generacion_len CHECK (char_length(codigo_generacion::text) = 36),
    CONSTRAINT chk_sello_len CHECK (sello_recepcion IS NULL OR char_length(sello_recepcion) = 40)
);

CREATE INDEX idx_dte_pago ON facturacion.dte_factura(pago_id);

-- ============================================================================
-- 7. DATOS DE PRUEBA (DML)
-- ============================================================================

INSERT INTO usuarios.usuario (nombre, correo, contrasena_hash, rol) VALUES
('Ana Martínez',   'ana.martinez@aeselsalvador.com',  'hash_demo_1', 'ADMIN'),
('Carlos Pérez',   'carlos.perez@aeselsalvador.com',  'hash_demo_2', 'OPERADOR_BODEGA'),
('Luis Hernández', 'luis.hernandez@aeselsalvador.com','hash_demo_3', 'FACTURACION');

INSERT INTO catalogos.comercio (nombre_comercial, nit, nrc, giro_comercial, correo_contacto, telefono, direccion) VALUES
('AES El Salvador',
'0614-010190-101-2',
'123456-7',
'Soluciones de energía solar',
'ventas@aeselsalvador.com',
'2506-9000',
'San Salvador'),

('AES Empresas',
'0614-020285-102-3',
'234567-8',
'Soluciones energéticas empresariales',
'empresas@aeselsalvador.com',
'2506-9001',
'Santa Tecla');

INSERT INTO catalogos.categoria (nombre, descripcion) VALUES

('Paneles Solares',
'Paneles fotovoltaicos para hogares y empresas'),

('Inversores',
'Inversores para sistemas de energía solar'),

('Baterías',
'Almacenamiento de energía'),

('Controladores',
'Controladores de carga'),

('Accesorios',
'Accesorios para instalación solar');

INSERT INTO catalogos.producto (comercio_id, categoria_id, nombre, descripcion, sku, precio_actual) VALUES
(1, 1, 'Panel Solar Monocristalino 550W', 'Panel solar de alta eficiencia para uso residencial', 'SOL-PS-001', 285.00),
(1, 2, 'Inversor Híbrido 5KW', 'Inversor para sistemas fotovoltaicos residenciales', 'SOL-INV-001', 950.00),
(2, 2, 'Inversor Trifásico 10KW', 'Inversor para instalaciones comerciales', 'SOL-INV-002', 1850.00);

INSERT INTO inventario.bodega (nombre, departamento, direccion) VALUES
('Bodega Central San Salvador', 'San Salvador', 'Zona Industrial, San Salvador'),
('Bodega Santa Tecla',          'La Libertad',  'Carretera Panamericana, Santa Tecla');

INSERT INTO inventario.inventario_bodega (producto_id, bodega_id, cantidad_disponible) VALUES
(1, 1, 10), (1, 2, 4),
(2, 1, 6),  (2, 2, 0),
(3, 1, 15), (3, 2, 8);

INSERT INTO ventas.cliente (tipo_cliente, nombre_completo, correo, telefono, dui, direccion) VALUES
('NATURAL', 'María López', 'maria.lopez@correo.com', '7000-1111', '01234567-8', 'Colonia Escalón, San Salvador');

INSERT INTO ventas.cliente (tipo_cliente, nombre_completo, correo, telefono, direccion) VALUES
('EMPRESA', 'Constructora del Valle S.A. de C.V.', 'compras@constructoradelvalle.sv', '2200-3000', 'Boulevard del Ejército, San Salvador');

INSERT INTO ventas.empresa_perfil (cliente_id, razon_social, nrc, nit, giro_comercial) VALUES
(2, 'Constructora del Valle S.A. de C.V.', '345678-9', '0614-030170-103-4', 'Construcción');

INSERT INTO ventas.cupon (codigo, tipo_descuento, valor, monto_minimo_compra, fecha_inicio, fecha_fin, limite_usos_global) VALUES
('BIENVENIDA10', 'PORCENTAJE', 10, 50.00, '2026-01-01', '2026-12-31', 500);

-- Pedido 1: cliente natural, con cupón
INSERT INTO ventas.pedido (cliente_id, cupon_id, estado, subtotal, descuento, total) VALUES
(1, 1, 'PAGO_APROBADO', 285.00, 28.50, 256.50);

INSERT INTO ventas.detalle_pedido (pedido_id, producto_id, bodega_id, cantidad, precio_unitario) VALUES
(1, 1, 1, 1, 285.00);

INSERT INTO ventas.pedido_historial_estado (pedido_id, estado_anterior, estado_nuevo, usuario_id, comentario) VALUES
(1, NULL, 'CREADO', 1, 'Pedido creado por el cliente'),
(1, 'CREADO', 'PAGO_APROBADO', 3, 'Pago verificado y aprobado');

INSERT INTO ventas.pago (pedido_id, metodo_pago, monto, estado_pago, referencia_transaccion) VALUES
(1, 'TARJETA', 256.50, 'APROBADO', 'TXN-000123456');

INSERT INTO facturacion.dte_factura
    (pago_id, tipo_dte, numero_control, subtotal, descuento, iva, retencion_1pct, total, estado_mh)
VALUES
    (1, 'FCF', 'DTE-01-M001P001-000000000000001', 285.00, 28.50, 33.15, 0, 256.50, 'PROCESADO');

-- Pedido 2: empresa adquiere un inversor trifásico para proyecto fotovoltaico
INSERT INTO ventas.pedido (cliente_id, estado, subtotal, descuento, total) VALUES
(2, 'CREADO', 1850.00, 0, 1850.00);

INSERT INTO ventas.detalle_pedido (pedido_id, producto_id, bodega_id, cantidad, precio_unitario) VALUES
(2, 3, 1, 1, 1850.00);

INSERT INTO ventas.pedido_historial_estado (pedido_id, estado_anterior, estado_nuevo, usuario_id, comentario) VALUES
(2, NULL, 'CREADO', 1, 'Pedido empresarial creado');

-- ============================================================================
-- 8. CONSULTAS DE VALIDACIÓN (para probar el modelo)
-- ============================================================================

-- Stock consolidado por producto y bodega
-- SELECT p.nombre, b.nombre AS bodega, ib.cantidad_disponible
-- FROM inventario.inventario_bodega ib
-- JOIN catalogos.producto p ON p.producto_id = ib.producto_id
-- JOIN inventario.bodega b ON b.bodega_id = ib.bodega_id;

-- DTE emitidos con datos del cliente
-- SELECT d.numero_control, d.tipo_dte, d.total, c.nombre_completo
-- FROM facturacion.dte_factura d
-- JOIN ventas.pago pg ON pg.pago_id = d.pago_id
-- JOIN ventas.pedido pe ON pe.pedido_id = pg.pedido_id
-- JOIN ventas.cliente c ON c.cliente_id = pe.cliente_id;


SELECT table_schema, table_name
FROM information_schema.tables
WHERE table_schema IN ('usuarios','catalogos','inventario','ventas','facturacion')
ORDER BY table_schema, table_name;


SELECT table_schema, table_name
FROM information_schema.tables
WHERE table_schema IN ('usuarios','catalogos','inventario','ventas','facturacion')
ORDER BY table_schema, table_name;