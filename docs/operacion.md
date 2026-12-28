# Operación — cuentas del personal (SEC-20)

Para el admin del gimnasio. Todo se hace en el panel de Supabase del proyecto
(https://supabase.com/dashboard). Los pasos con SQL se corren en **SQL Editor**
(menú de la izquierda). Cambia los datos de ejemplo (`ana@ejemplo.com`,
`Ana López`) por los reales.

> Los nombres de los menús del panel pueden cambiar un poco con el tiempo. Si
> no encuentras uno, busca la opción equivalente en esa misma sección.

## Regla: una cuenta por persona

- Cada persona del personal tiene **su propia cuenta**, con su email y una
  contraseña que solo ella conoce.
- **Nunca se comparte una cuenta** (nada de «recepcion@…» para todos). Cada
  cobro, check-in y edición de pago guarda quién lo hizo (`registrado_por`,
  `editado_por`). Con una cuenta compartida, ese dato no sirve.
- Si alguien deja el gimnasio, se le quita el acceso a **su** cuenta (ver
  abajo). No se cambia la contraseña de una cuenta compartida.
- Roles: `admin` (dueño o encargado), `recepcion` (mostrador: alta, cobro y
  check-in) y `coach` (ve alumnos y registra asistencia). Detalle en
  `docs/permisos.md`.

## Política de contraseñas

Mínimo **8 caracteres, con letras y números**.

### En el proyecto real (una sola vez)

1. Panel → **Authentication** → **Sign In / Providers** → **Email**.
2. En la configuración de contraseñas:
   - **Minimum password length**: `8`
   - **Password requirements**: *letters and digits* (letras y dígitos)
3. Guarda.

No uses `supabase config push` para esto: sube **toda** la configuración local
(URLs de `127.0.0.1`, etc.) al proyecto real.

En local ya está en `supabase/config.jsonc` (`minimum_password_length: 8`,
`password_requirements: "letters_digits"`). Para que tome efecto hay que hacer
`npx supabase stop` y luego `start`.

## Dar de alta a una persona del personal

El registro público está cerrado, así que la cuenta la crea el admin.

1. Panel → **Authentication** → **Users** → **Add user** → **Create new user**.
2. **Email**: el de la persona.
3. **Password**: **que la escriba ella misma**, en tu computadora y frente a
   ti, sin decírtela. Mínimo 8 caracteres, con letras y números; si no
   cumple, el panel la rechaza.
4. Marca **Auto Confirm User**.
5. **Create user**.
6. En **SQL Editor**, dale su nombre y su rol (`admin`, `recepcion` o `coach`):

```sql
insert into public.usuarios (id, nombre, rol)
select id, 'Ana López', 'recepcion'
from auth.users
where email = 'ana@ejemplo.com';
```

7. Verifica (debe salir una fila con `activo = true`):

```sql
select u.nombre, u.rol, u.activo, a.email
from public.usuarios u
join auth.users a on a.id = u.id
where a.email = 'ana@ejemplo.com';
```

Sin el paso 6, la persona puede iniciar sesión pero **no ve nada**: una
cuenta sin fila en `usuarios` no tiene rol.

No se usa la invitación por correo. El correo de Supabase sin SMTP propio solo
llega a miembros del equipo del proyecto, y la app todavía no tiene una
pantalla para que la persona ponga su contraseña desde el enlace.

## Cambiar el rol de alguien

```sql
update public.usuarios
set rol = 'coach'        -- admin, recepcion o coach
where id = (select id from auth.users where email = 'ana@ejemplo.com');
```

Toma efecto en su siguiente acción en la app; puede tener que recargar la
página. Nadie puede cambiarse **su propio** rol desde la app: lo hace otro
admin o se corre aquí en el SQL Editor.

## Quitar el acceso a alguien que se va

**No borres la cuenta.** Su nombre tiene que seguir apareciendo en los pagos,
check-ins y ediciones que hizo. Además, si ya cobró o registró algo, Supabase
**no deja** borrarla («violates foreign key constraint»). Si nunca hizo nada,
sí la borra, y se pierde de la lista del personal.

En su lugar, corre esto en el **SQL Editor**:

```sql
-- 1) Sin acceso en la app, de inmediato (aunque tenga una sesión abierta)
update public.usuarios
set activo = false
where id = (select id from auth.users where email = 'ana@ejemplo.com');

-- 2) Que no pueda volver a iniciar sesión
update auth.users
set banned_until = '2999-12-31'
where email = 'ana@ejemplo.com';

-- 3) Cerrar sus sesiones abiertas
delete from auth.sessions
where user_id = (select id from auth.users where email = 'ana@ejemplo.com');
```

Qué hace cada paso:
1. `activo = false`: la app la trata como «sin rol». No ve alumnos, pagos ni
   usuarios, y no puede cobrar ni registrar check-ins. Toma efecto en su
   siguiente acción.
2. `banned_until`: el inicio de sesión responde «User is banned».
3. Borrar sus sesiones: no puede renovar la sesión que tenía abierta.

Sus pagos, check-ins y ediciones se quedan con su nombre.

Si el panel muestra una opción **Ban user** en el detalle del usuario
(Authentication → Users), equivale al paso 2; los pasos 1 y 3 se siguen
haciendo con SQL.

Un admin no puede desactivarse a sí mismo desde la app. Así nunca se queda el
gimnasio sin admin por accidente.

### Reactivar a alguien que regresa

```sql
update public.usuarios
set activo = true
where id = (select id from auth.users where email = 'ana@ejemplo.com');

update auth.users
set banned_until = null
where email = 'ana@ejemplo.com';
```

Inicia sesión con su misma contraseña.

## Ver el personal

```sql
select u.nombre, u.rol, u.activo, a.email,
       a.banned_until is not null and a.banned_until > now() as bloqueado,
       a.last_sign_in_at as ultimo_ingreso
from public.usuarios u
join auth.users a on a.id = u.id
order by u.activo desc, u.rol, u.nombre;
```

Cuentas de Auth **sin** fila en `usuarios`. No ven nada; revisa si alguna
sobra:

```sql
select a.email, a.created_at
from auth.users a
left join public.usuarios u on u.id = a.id
where u.id is null;
```
