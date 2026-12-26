# Desarrollo de ActionsWatcher

[English](DEVELOPMENT.md)

Swift Package Manager organiza el proyecto en tres targets, `ActionsWatcher`, `ActionsWatcherCore` y `ActionsWatcherCoreTests`. Usa los frameworks del SDK de macOS.

## Compilar y ejecutar

Instala las herramientas indicadas en el README y ejecuta estos comandos desde la raíz del repositorio. [Requisitos de compilación](../README.es.md#compilar-y-abrir)

```sh
./scripts/build-app.sh
open build/ActionsWatcher.app
```

`build-app.sh` compila en modo release, crea el bundle, genera el icono desde código y aplica la firma. `CONFIGURATION=debug ./scripts/build-app.sh` genera un bundle de depuración. Para trabajar desde Xcode, abre `Package.swift`. Para generar el bundle `.app`, usa el script.

`scripts/swift-local.sh` mantiene las cachés y la configuración de SwiftPM en `.build/`. Desactiva el sandbox adicional de SwiftPM para permitir ejecutar el compilador en entornos que ya imponen su propio sandbox. No configura el sandbox de la app.

Los directorios `.build/`, `.swiftpm/`, `build/` y `artifacts/` se excluyen de Git. El empaquetado usa la arquitectura del Mac que compila y firma ad hoc por defecto. La variable `SIGN_IDENTITY` permite elegir otra identidad para la firma. `install.sh` también la lee del archivo `.signing-identity`, que Git no sigue, verifica la firma y reemplaza la copia de `~/Applications`. La distribución de un binario con Developer ID requiere configurar Hardened Runtime, un sello de tiempo seguro y la notarización según la guía de Apple. [Notarización de software para macOS](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution)

Incluye el aviso de copyright y el texto de la licencia cuando distribuyas copias del proyecto. [Licencia MIT](../LICENSE)

## Arquitectura

| Componente | Responsabilidad |
| --- | --- |
| `ActionsWatcherApp.swift` | Ciclo de vida, `NSStatusItem`, popover, menú y atajos, notificaciones y renders nativos. |
| `MonitorEngine.swift` | Sesión, ciclo de consultas, reintentos, investigación de fallos y eventos. |
| `MonitorSummary.swift` | Resumen único que muestran el título del panel y el icono de la barra de menús, y plurales. |
| `ActionsAllowance.swift` | Consumo incluido de Actions que queda en el mes, según el plan y el informe de facturación. |
| `MonitorLedger.swift` | Memoria persistente de ejecuciones procesadas, fallos abiertos y descartes. |
| `Attention.swift` | Reglas que deciden qué es un fallo abierto. |
| `ReleaseTrain.swift` | Etapas de un cambio desde el PR hasta producción. |
| `RunDiagnosis.swift`, `LogExcerpt.swift` | Causa de un fallo y extracto de su log. |
| `ClaudeHandoff.swift` | Texto y enlace para Claude Code. |
| `MonitorStore.swift` | Estado de la interfaz, preferencias, temporizador de consultas y cambios de red. |
| `Notifier.swift` | Notificaciones de macOS y sus acciones. |
| `RootView.swift`, `DashboardView.swift` | Pantallas del panel, encabezado, **Ahora** e **Historial**. |
| `InboxRows.swift` | Filas de fallos, releases y ejecuciones, con sus menús contextuales. |
| `Components.swift` | Botones, filas agrupadas, avisos y la vista desplazable que se ajusta a su contenido. |
| `SettingsWindow.swift`, `SettingsView.swift` | Ventana de Ajustes y sus paneles. |
| `RepositoriesView.swift`, `OnboardingView.swift` | Selector de repositorios y primera conexión. |
| `Credentials.swift` | Lectura de la sesión de GitHub CLI y almacenamiento de tokens personales en Keychain. |
| `GitHubClient.swift` | Consultas GET a GitHub, caché ETag en memoria, paginación y límites de solicitudes. |
| `Models.swift` | Estados, papel de cada workflow, validación de repositorios y ordenación. |
| `WorkflowProgress.swift` | Conteo de progreso, prioridad de jobs y abreviación de hashes para la interfaz. |
| `ProgressVisuals.swift` | Iconos de estado, etapas de un cambio, segmentos de pasos y tira de actividad reciente. |
| `RunDetailView.swift` | Causa del fallo y lista de jobs desplegables. |
| `Theme.swift` | Colores adaptables, medidas y formatos de tiempo. |

El motor y el cliente HTTP son actores, y el estado de la interfaz está aislado al actor principal. El motor devuelve una instantánea por ciclo con el estado que se muestra y los eventos que se anuncian. La interfaz no toma decisiones de seguimiento.

Se consultan hasta tres repositorios a la vez. Cada uno aporta sus 100 ejecuciones más recientes y los 40 PR actualizados más recientemente. Cada diez ciclos se buscan también ejecuciones activas más antiguas y se actualizan la lista de workflows, la rama principal y los fallos sin resolver que salieron de la lista. Las respuestas sin cambios devuelven 304 y reutilizan el valor ya decodificado.

La facturación se lee aparte del ciclo, cada 10 minutos, o al actualizar manualmente si la última lectura tiene más de un minuto. Sus errores nunca afectan el estado de la conexión. GitHub no expone el saldo incluido, así que `ActionsAllowance.includedByPlan` lo copia de la documentación y hay que actualizarlo si GitHub lo cambia.

Un ciclo fallido se reintenta a los 30 segundos con el intervalo predeterminado, y la espera se duplica hasta 5 minutos. La actualización manual, el regreso de la suspensión y la recuperación de la red omiten esa espera, pero nunca un límite de GitHub. Un 401 vuelve a leer el token una vez antes de pedirle algo al usuario. La app nunca detiene `gh auth token` antes de tiempo, porque interrumpir una renovación puede perder la sesión guardada.

Los logs salen del endpoint por paso, que redirige a un almacenamiento temporal en otro host. `RedirectGuard` elimina el token de cualquier redirección que salga del origen de la API. Si `LogExcerpt` no reconoce una causa, muestra las últimas líneas y no la inventa. Para admitir otra herramienta, añade una regla y una prueba con una muestra de su salida.

Los jobs se consultan por intento, con paginación, cuando se abre una ejecución y cuando esa ejecución se actualiza. La lista muestra primero los jobs fallidos, activos y en espera, en ese orden, y agrupa los cancelados y omitidos al final. No infiere un grafo de dependencias.

Las animaciones de actividad usan `TimelineView`. La visibilidad del popover controla su pausa, y la preferencia **Reducir movimiento** desactiva el movimiento continuo y las transiciones.

El panel mide 380 puntos de ancho y crece con su contenido hasta 600. Usa cinco estilos de texto del sistema, de `title3` a `caption`, un radio de 10 para los grupos y de 6 para los controles, y separaciones de 4, 8, 12 o 16. Cada pantalla tiene como máximo un botón destacado. El popover toma su apariencia de la app porque, de forma predeterminada, copia la de la barra de menús, que puede ser oscura en modo claro. También pinta un fondo opaco para que el texto se lea sobre cualquier ventana.

## Datos y compatibilidad del nombre

El nombre de producto, ejecutable y paquete es **ActionsWatcher**. Se conserva el identificador interno `dev.tavodev.actions-bar` en `Info.plist` y en el servicio de Keychain para mantener el acceso a preferencias y credenciales de la app anterior. Cambiar estos identificadores requiere planificar una migración de datos.

Las preferencias guardan repositorios seleccionados, nombre de la cuenta, modo de conexión, intervalo, tema, opciones de notificación y carpetas locales. La memoria del motor es un archivo JSON con permisos `0600` en `~/Library/Application Support/ActionsWatcher/`. Nunca contiene logs ni tokens. Los tokens personales se almacenan en Keychain; los obtenidos de GitHub CLI y la caché de respuestas se conservan en memoria. Desconectar no cierra la sesión de `gh`.

## Validación

```sh
./scripts/swift-local.sh test
./scripts/build-app.sh
codesign --verify --strict build/ActionsWatcher.app
plutil -lint build/ActionsWatcher.app/Contents/Info.plist
git diff --check
```

Las pruebas usan respuestas HTTP simuladas y verifican las reglas de progreso, estados y ordenación, el seguimiento de finalizaciones, los reintentos, la paginación y los límites de solicitudes. La lista de comprobaciones manuales al final de esta sección cubre la interfaz y la conexión con una cuenta real.

Con el bundle compilado y una sesión gráfica de macOS activa, puedes generar capturas con datos ficticios sin conectar GitHub.

```sh
build/ActionsWatcher.app/Contents/MacOS/ActionsWatcher --preview artifacts/previews
```

Las vistas del panel son `dashboard`, `undo`, `history`, `history-dismissed`, `calm`, `detail`, `detail-failure`, `detail-waiting`, `setup-repositories` y `onboarding`. Las de Ajustes son `settings-general`, `settings-repositories`, `settings-notifications` y `settings-claude`. Cada una tiene una versión oscura `.png` y otra clara `-light.png`. El render usa AppKit para incluir los controles nativos. Requiere acceso a los servicios gráficos de macOS; un sandbox puede bloquear ese acceso aunque la compilación funcione.

El mismo comando genera tres pares de imágenes del indicador de actividad. Puedes comparar los pares con Python 3.

```sh
python3 - <<'PY'
from pathlib import Path

for name, expected_equal in [
    ("motion", False),
    ("reduced-motion", True),
    ("paused-motion", True),
]:
    first = Path(f"artifacts/previews/{name}-1.png").read_bytes()
    second = Path(f"artifacts/previews/{name}-2.png").read_bytes()
    assert (first == second) == expected_equal, name
    print(f"{name}: OK")
PY
```

Esta comparación comprueba el movimiento del indicador y sus estados de pausa; no sustituye una revisión del resto de las transiciones o una prueba de clics y navegación.

Para una revisión manual, conecta GitHub, selecciona repositorios, abre una ejecución, despliega sus jobs, descarta un fallo y deshazlo, prueba los atajos, abre Ajustes y comprueba una notificación de finalización. Cambia macOS entre claro y oscuro con el panel abierto. Revisa también el comportamiento con **Reducir movimiento** activado.
