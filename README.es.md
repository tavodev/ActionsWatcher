# ActionsWatcher

[English](README.md)

Una app nativa de macOS para seguir GitHub Actions desde la barra de menús. SwiftUI + AppKit, sin dependencias externas ni servicios intermediarios.

Sigue cada cambio desde el PR hasta producción y guarda silencio hasta que algo falla o te toca actuar. Cuando una ejecución falla, muestra el error del log y puede abrir Claude Code en tu copia local con el contexto ya escrito.

## Compilar y abrir

La app requiere **macOS 14 o posterior**. Para compilarla, necesitas **Swift 6** y el **SDK de macOS 15 o posterior**, disponibles con Xcode 16 o sus Command Line Tools y en versiones posteriores compatibles con tu Mac. [Requisitos de Xcode](https://developer.apple.com/xcode/system-requirements/)

Desde la raíz del repositorio, compila y abre la app con este comando.

```sh
./scripts/run.sh
```

Para explorar datos ficticios sin conectar GitHub, cierra cualquier instancia abierta de ActionsWatcher y ejecuta el modo demo.

```sh
./scripts/run.sh --demo
```

El script deja la app en `build/ActionsWatcher.app` y reemplaza la copia que esté abierta. Aparece en la barra de menús. El binario se compila para la arquitectura del Mac actual y se firma ad hoc para uso local.

Para el uso diario, instala una copia firmada en `~/Applications`.

```sh
security find-identity -v -p codesigning   # copia el hash de tu propia identidad
echo HASH_DE_TU_IDENTIDAD > .signing-identity   # Git no lo sigue
./scripts/install.sh
```

Vuelve a ejecutar `./scripts/install.sh` para actualizar. Con una identidad estable, macOS conserva el permiso de notificaciones y el acceso a Keychain entre versiones. Sin `.signing-identity`, el script firma ad hoc.

## Conectar GitHub

Puedes usar una sesión existente de GitHub CLI con el botón **Usar mi sesión de GitHub CLI**. La app busca `gh` en las rutas habituales de Homebrew y mantiene su token en memoria durante la sesión. Recuerda con qué cuenta te conectaste y la sigue usando aunque ejecutes `gh auth switch`. Puedes iniciar sesión con `gh auth login --hostname github.com` o usar un token personal.

Para conectar con un token personal de acceso granular, sigue estos pasos.

1. Abre **Conectar con un token personal → Crear token**.
2. Selecciona un propietario de recursos y los repositorios que quieres monitorear.
3. Asigna acceso de lectura a **Actions**, **Checks**, **Contents** y **Pull requests**. GitHub incluye acceso de lectura a **Metadata** en estos tokens. Solo **Actions** es obligatorio. Sin los demás, la app no reconoce tiempos agotados ni bloqueos por pagos, no comprueba ramas eliminadas y no sigue los PR. Para ver los minutos de Actions que te quedan, asigna también lectura al permiso de cuenta **Plan**.
4. Pega el token en la app, pulsa **Conectar** y elige los repositorios que quieras seguir.

Cada token granular se limita a un propietario de recursos. Para repositorios privados de una organización, GitHub puede solicitar autenticación SSO al crear el token y la organización puede exigir su aprobación. La app se conecta a `github.com`. [Tokens personales de GitHub](https://docs.github.com/en/authentication/keeping-your-account-and-data-secure/managing-your-personal-access-tokens) · [Autorización SSO](https://docs.github.com/en/enterprise-cloud@latest/authentication/authenticating-with-single-sign-on/authorizing-a-personal-access-token-for-use-with-single-sign-on)

## Uso diario

La pestaña **Ahora** responde una pregunta: ¿tengo que hacer algo?

- **Requiere atención** muestra lo que está roto ahora, con la causa en un máximo de tres líneas. **Arreglar con Claude** abre Claude Code. Haz clic en la fila para ver el extracto del log y los jobs. **Descartar** oculta ese intento; si vuelve a fallar, aparece de nuevo.
- **Te toca** muestra los cambios que te esperan: un PR listo para merge, uno con conflictos o un release listo para desplegar. **Ocultar** lo quita hasta que avance.
- **En curso** muestra los cambios que avanzan solos y el resto de las ejecuciones activas.
- **Recién publicado** muestra los releases que llegaron a producción en las últimas 6 horas.

Después de ocultar algo, **Deshacer** queda visible durante 8 segundos. Más tarde puedes usar **Recuperar** en **Historial**.

La pestaña **Historial** conserva la lista completa con búsqueda y filtros. Abre cualquier ejecución para ver sus jobs y despliega un job para ver sus pasos. Haz clic derecho en una fila para ver más acciones, como copiar su enlace.

El título del panel y el icono de la barra de menús muestran el mismo resumen, por prioridad: fallos, problemas de sesión o conexión, cambios que te esperan y trabajo en curso. De los cambios que te esperan, la barra de menús solo cuenta los releases. Ni el trabajo en curso ni un problema de conexión ocultan un fallo. Si un repositorio no se pudo leer, la app no afirma que todo está bien.

### Minutos de Actions restantes

La parte inferior de **Ahora** muestra cuántos minutos incluidos le quedan este mes a tu cuenta personal y cuándo se renuevan. Cambia a naranja al llegar al 10 % y a rojo al agotarse. Haz clic para abrir la facturación en GitHub.

GitHub otorga ese saldo en dólares y su API solo informa el consumo. La app resta ese consumo del saldo documentado de tu plan, 12 USD en Free y 18 USD en Pro, y muestra el resultado en minutos estándar de Linux. Un minuto de Windows gasta cerca de 1.7 y uno de macOS, cerca de 10. Los repositorios públicos no cuentan. La cifra es una estimación, no incluye organizaciones y se oculta en otros planes. [Facturación de GitHub Actions](https://docs.github.com/en/billing/concepts/product-billing/github-actions)

Con GitHub CLI, el token necesita el permiso `user`. Si no ves los minutos, ejecuta este comando y vuelve a abrir la app.

```sh
gh auth refresh -h github.com -s user
```

### Atajos de teclado

| Atajo | Acción |
| --- | --- |
| `⌘1`, `⌘2` | Mostrar **Ahora** o **Historial** |
| `⌘F` | Buscar en **Historial** |
| `⌘R` | Actualizar ahora |
| `⌘,` | Abrir **Ajustes** |
| `Esc` | Volver desde una ejecución |
| `⌘W`, `⌘Q` | Cerrar la ventana o salir |

### Qué cuenta como fallo

- Cuenta el último resultado de cada workflow y rama. Las ejecuciones canceladas u omitidas no ocultan un fallo anterior.
- Una ejecución que GitHub detuvo por superar su tiempo máximo cuenta como fallo, aunque GitHub la marque como cancelada.
- Se ignoran los fallos de ramas eliminadas o PR cerrados. Los despliegues fallidos no caducan.
- Si GitHub bloquea Actions por pagos o por el límite de gasto, verás un solo aviso y no uno por ejecución.

### Seguimiento de releases

La app deduce el papel de cada workflow por su nombre y su archivo. Un nombre con `deploy` y `staging`, `preview` o `dev` es staging. Un nombre con `deploy` y `prod`, o solo `deploy`, es producción. Los demás son validaciones. Las ejecuciones se enlazan con el PR mediante su último commit y el commit del merge, sin configurar nada. Los PR hacia la rama principal se tratan como releases.

### Arreglar con Claude

El botón abre un enlace `claude-cli://` con el repositorio, el commit, el job, el paso y el extracto del log. **No se envía nada hasta que presionas Enter en Claude.** El texto marca el contenido del log como datos, no como instrucciones. Claude se abre en la copia local donde lo usaste por última vez. Si no la encuentra, elige la carpeta en **Ajustes → Claude Code**. El enlace no cambia de rama. [Enlaces de Claude Code](https://code.claude.com/docs/en/deep-links)

### Notificaciones

De forma predeterminada recibes un aviso cuando algo falla o se queda colgado, cuando un release te espera y cuando llega a producción. Los éxitos son silenciosos. También se avisan las ejecuciones que terminan entre dos consultas, durante la suspensión o con la app cerrada; si son más de tres a la vez, se agrupan. La primera vez que añades un repositorio, su historial no genera avisos.

La app consulta cada 15, 30, 60 o 120 segundos, y al menos cada 10 mientras algo está en curso. Si falla la red, reintenta sola.

La app sigue los workflows de Actions. Si tu workflow termina antes que un despliegue en otro proveedor, el estado del despliegue externo no está incluido.

## Datos y credenciales

ActionsWatcher consulta directamente la API de GitHub mediante solicitudes de lectura y funciona sin analítica. Guarda los tokens ingresados manualmente en Keychain y los tokens obtenidos de GitHub CLI solo en memoria. Las preferencias locales incluyen los repositorios seleccionados, el nombre de la cuenta, el modo de conexión, el intervalo, el tema, las opciones de notificación y las carpetas locales. `~/Library/Application Support/ActionsWatcher/ledger.json` recuerda qué ejecuciones ya se procesaron, con sus títulos y ramas. Solo tu usuario puede leerlo. Los logs se quedan en memoria. El contexto de un fallo sale de la app únicamente cuando abres Claude o lo copias, y en el texto del aviso si mantienes esa opción activa.

**Desconectar** elimina el token que guarda la app, su memoria local y la selección de repositorios. Tu sesión de GitHub CLI sigue disponible.

## Apariencia

De forma predeterminada, ActionsWatcher sigue la apariencia clara u oscura de tu Mac. Para usar siempre una, elige **Claro** u **Oscuro** en **Ajustes → General → Tema**. También respeta el ajuste **Aumentar contraste** de macOS. Los fondos y los textos usan tonos neutros.

| Uso | Claro | Oscuro |
| --- | --- | --- |
| Acento | `#22396F` | `#FCF1D0` |
| Éxito | `#1F7A3A` | `#6FD58A` |
| Espera | `#8F5400` | `#FFB454` |
| Fallo | `#BF2C27` | `#FF8078` |

Los colores van acompañados de iconos y etiquetas. Los controles incluyen nombres de accesibilidad y los títulos abreviados ofrecen el texto completo al pasar el cursor.

## Desarrollo y validación

```sh
./scripts/swift-local.sh test
./scripts/build-app.sh
codesign --verify --strict 'build/ActionsWatcher.app'
```

Las pruebas del núcleo usan respuestas HTTP simuladas. Consulta la guía para conocer la arquitectura, generar capturas PNG de la demo y verificar la app localmente. [Guía de desarrollo](docs/DEVELOPMENT.es.md) · [Historial de cambios](CHANGELOG.es.md)

## Estructura

- `Sources/ActionsWatcherCore`: motor de seguimiento, cliente HTTP y reglas.
- `Sources/ActionsWatcher`: interfaz, barra de menús, ajustes, Keychain y notificaciones.
- `Tests/ActionsWatcherCoreTests`: pruebas del cliente y comportamiento de monitoreo.
- `scripts`: compilación, empaquetado, instalación y generación del icono en código.
- `Resources`: metadatos del bundle de macOS.
- `docs`: notas de desarrollo y validación.

## Licencia

ActionsWatcher se distribuye bajo la licencia MIT. [Texto de la licencia](LICENSE)
