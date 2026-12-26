# Historial de cambios

[English](CHANGELOG.md)

## Sin publicar

### Versión `2.0.0` (build `3`)

- Seguimiento de cada cambio desde el PR hasta producción, con un aviso cuando te toca hacer merge o desplegar.
- Nueva pestaña **Ahora** solo con lo que requiere acción. La lista completa pasó a **Historial**.
- Job, paso y extracto del log de cada fallo, y apertura de Claude Code con ese contexto.
- Detección de ejecuciones que superaron su tiempo máximo y de bloqueos de Actions por pagos.
- Se ignoran los fallos de ramas eliminadas y PR cerrados. Las ejecuciones activas, canceladas u omitidas ya no ocultan un fallo.
- Avisos de ejecuciones que terminan entre consultas, durante la suspensión o con la app cerrada.
- Inicio y recuperación sin red, cuenta de `gh` fija y nueva lectura del token si caduca.
- Éxitos silenciosos de forma predeterminada. El ajuste anterior de éxitos no se conserva.
- La app sigue la apariencia clara u oscura y el ajuste de contraste de tu Mac, o el tema claro u oscuro que elijas en **Ajustes**. Se retiraron el tema azul fijo y el cursor de mano.
- Panel rediseñado que adapta su altura, agrupa filas relacionadas y destaca una sola acción a la vez.
- Opción de deshacer un descarte o recuperarlo después desde **Historial**.
- Un solo resumen para el panel y el icono de la barra de menús, que ya no indica calma si un repositorio no se pudo leer.
- **Ajustes** se abre en su propia ventana e incluye repositorios, notificaciones y Claude Code.
- Los jobs se despliegan en su lugar para mostrar sus pasos, y las filas tienen menús contextuales.
- Minutos de Actions que le quedan a tu plan personal y cuándo se renuevan.
- Atajos de teclado para pestañas, búsqueda, actualización, ajustes, cerrar y salir.
- `scripts/install.sh` firma con una identidad estable e instala en `~/Applications`.
- Corrección de pegar y seleccionar todo en los campos de texto, de las duraciones erróneas en ejecuciones antiguas y del consumo de CPU con el panel cerrado.

### Versión `1.0.0` (build `2`)

Primera versión local de **ActionsWatcher**.

- App nativa de barra de menús para macOS 14 o posterior, implementada con SwiftUI y AppKit.
- Conexión mediante GitHub CLI o token personal almacenado en Keychain.
- Selección de hasta 10 repositorios y seguimiento de ejecuciones activas y recientes.
- Búsqueda, filtros y gráfico interactivo de actividad reciente.
- Anillo de progreso, mapa de jobs, barras de pasos e inspector del paso actual.
- Animaciones que respetan **Reducir movimiento** y la visibilidad del panel.
- Cursor de mano en elementos seleccionables y conservación del cursor de texto en los campos de entrada.
- Paleta azul marino y crema, con colores semánticos para los resultados.
- Notificaciones de fallos y éxitos, intervalos configurables e inicio con macOS.
- Consultas condicionales, paginación, seguimiento de ejecuciones largas y espera ante errores o límites de GitHub.
- Modo de demostración, scripts de compilación y empaquetado, renders nativos y 24 pruebas del núcleo.
- Cambio de nombre de Actions Bar a ActionsWatcher, manteniendo los identificadores internos de preferencias y Keychain.
