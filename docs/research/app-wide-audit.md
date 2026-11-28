# Auditoría transversal de amp antes de reestructurar Settings

28 de noviembre de 2026 · Base revisada: `b14ec44`, cuyo código de aplicación corresponde a `0709529`.

## Alcance y grado de comprobación

Se revisaron los flujos de biblioteca/escaneo/importación, reproducción y mezcla, búsqueda, listas nativas, carátulas/cachés, letras, etiquetas, widgets, acciones rápidas, transferencia Wi-Fi, persistencia, navegación y validación de entregas. Esta revisión amplía las auditorías de [AutoMix](apple-music-automix.md) y [Settings](settings-audit.md); no convierte todos sus hallazgos en problemas nuevos independientes.

Niveles de evidencia:

- **Código:** la rama o política está presente en el código; se explica qué condición la activa. No implica que se haya provocado en el teléfono del usuario.
- **SQL reproducido:** escenario controlado con el esquema SQLite real del repositorio y un port del hash de identidad; no ejecuta el scanner Swift de iOS.
- **Flujo modelado:** secuencia ilustrativa sustentada en guards y callbacks del código, sin render de audio.
- **Pendiente en iPhone:** riesgo o decisión de UX que necesita una prueba funcional/visual; no se declara defecto reproducido.

En esta entrega se ejecutaron los 10 tests de herramientas Python existentes y los probes de la auditoría. No hay Swift/Xcode disponible en el entorno local de ejecución. No se ha ejecutado una nueva suite iOS ni medido batería, fluidez o respuesta física del widget. Se revisaron resultados históricos de CI identificando su revisión exacta. No se modifican pantallas, archivos musicales ni preferencias.

## Resumen de prioridad

**Antes del orden visual de Settings conviene resolver la durabilidad de datos y los conflictos de reproducción.** Después, unificar la coherencia de tipografía, idioma, carátulas y navegación por colecciones. Las animaciones y los casos dependientes de iOS requieren una ronda de dispositivo con criterios claros, no ajustes especulativos del diseño.

P1: puede perderse la asociación/durabilidad de datos o incumplirse una intención de reproducción/accesibilidad. P2: coherencia, estado/feedback, navegación y mantenimiento. No se ha demostrado aquí una incidencia P0 que afecte incondicionalmente a todas las instalaciones.

## Hallazgos concretos

### A01 · P1 · La biblioteca puede pasar a memoria sin avisar

**Código:** `Amp/App/AppServices.swift:26` abre la base persistente con `try?` y, si falla, usa `LibraryDatabase.inMemory()`. El contenedor de servicios no expone a la UI si está usando almacenamiento temporal ni la causa del fallo.

Condición: fallo de apertura/migración/acceso de la base real. La sesión puede seguir permitiendo cambios como playlists y favoritos, pero esos cambios no quedan en esa base persistente. Esto no prueba que el SQLite anterior se borre ni que el usuario ya haya sufrido una pérdida.

Corrección: distinguir error recuperable, modo temporal y biblioteca normal; mostrar un estado persistente y conservar diagnóstico/archivo original. Permitir reintentar o recuperación explícita. No presentar el modo temporal como una sesión plenamente persistida ni sustituir el archivo dañado silenciosamente.

Aceptación: inyectar un fallo de apertura y comprobar el aviso, el alcance de las acciones permitidas y la recuperación de la base original.

### A02 · P1 · Los errores al guardar JSON se descartan

**Código:** `Amp/Core/Settings/SettingsStore.swift:17`, `22`, `34`. `load()` devuelve nil tanto si falta el archivo como si existe pero no puede leerse/decodificarse. `save()` y `saveNow()` usan `try?` al escribir. Los stores ya cambiaron su estado observable antes de saber si ese estado es durable.

Condición: almacenamiento sin espacio, permisos/archivo protegido, error de codificación o JSON inválido. Puede parecer que se guardaron preferencias/cola/transiciones, pero al reiniciar volver a un estado anterior o por defecto. Una escritura posterior puede además sustituir un JSON ilegible sin conservarlo para recuperación.

Corrección: lectura con estados «ausente / válido / dañado / inaccesible» y escritura con resultado observable. Conservar el archivo fallido antes de una recuperación. Agrupar avisos de guardado para no mostrar un modal por cada movimiento de slider. La escritura atómica existente debe mantenerse: resuelve una parte distinta del problema.

### A03 · P1 · Un inventario incompleto puede interpretarse como archivos eliminados

**Código:** `LibraryScanner.audioFiles` (`Amp/Core/Library/LibraryScanner.swift:90`) devuelve un array vacío si no obtiene enumerador y omite entradas cuyas propiedades no puede leer. No usa un resultado que certifique si la enumeración terminó correctamente. `scan()` calcula ausencias y `write()` elimina esas filas de `songs` en la línea 175.

Condición: error de acceso/enumeración de la carpeta o de sus entradas. La transacción protege contra una escritura interrumpida, pero no distingue una carpeta realmente vacía de un inventario parcial obtenido sin error propagado.

Impacto: retirada incorrecta del índice, con posible pérdida/desvinculación del estado asociado. **El scanner no está borrando en este caso los archivos de audio del teléfono.**

Corrección: un snapshot debe declarar completitud y errores. No confirmar eliminaciones a partir de una lectura incompleta; conservar entradas previamente conocidas como inaccesibles y ofrecer reintento. Validar aparte el caso legítimo de una carpeta vacía y el borrado real desde Files.

### A04 · P1 · Renombrar o mover un archivo cambia su identidad musical

**Código + SQL reproducido:** `LibraryScanner.songId(forPath:)` calcula `IdentityHash.of("file:<ruta>")`. El scanner considera desaparecido el ID anterior e inserta otro para la nueva ruta. No hay reasociación por contenido ni migración de referencias.

Probe: una canción favorita, con una entrada de playlist, estadística y marcador, pasa de `track.mp3` a `Album/renamed.mp3`. Con el esquema real, la playlist pasa de una canción visible a cero; la referencia antigua sigue almacenada pero huérfana. La canción nueva no hereda el favorito y sus consultas por ID nuevo no encuentran las estadísticas ni el marcador anteriores.

No es un borrado de todas las filas relacionadas: el esquema no tiene cascadas de claves foráneas para ese caso. El efecto comprobado es **desvinculación**; conviene preservar esos datos para poder recuperarlos.

Corrección: identidad estable separada de la ubicación o reconciliación de movimientos con evidencia suficiente. No unir canciones solo por título/duración: distintas versiones y copias deben seguir diferenciadas. Pruebas de rename, movimiento, duplicados auténticos y sustitución por un archivo diferente.

### A05 · P1 · «Terminar la canción» no bloquea una mezcla anticipada

**Código + flujo modelado:** `entryFinished` (`PlayerController.swift:596`) comprueba primero que el callback sea de la entrada actual y después `sleepTimerEndOfTrack`. `reevaluateTransition`, `checkTransition` (894) y `checkGapless` no consultan ese flag.

Secuencia: A es actual y el temporizador debe parar al acabar A; una mezcla automática inicia B antes del final de A; se confirma B como entrada actual. `AudioEngine.segmentFinished` (548) retira la pista saliente sin reenviar su final como evento de entrada actual; `releaseFinishedOutgoing` también puede detenerla al acabar el fade. Si ya hubiera un callback de A encolado, el guard del controller lo descartaría antes de comprobar el temporizador. El límite prometido para A no se aplica en esa frontera. Además, la programación gapless puede adelantar B antes de procesar la parada.

Corrección: fijar qué entrada debe terminar, impedir/cancelar preparación de sucesoras incompatible con esa intención y manejar explícitamente un temporizador activado durante una mezcla ya iniciada. Conservar las diferencias entre temporizador por minutos y «al terminar esta pista».

Aceptación: pista sola, cola, repeat, crossfade, Smart Blend, temporizador durante preparación/solapamiento, pausa y reanudación.

### A06 · P1 · Recuperarse de un archivo ilegible puede iniciar audio estando pausado

**Código:** `PlayerController.seek(to:)` llama a `handleError(entry)` si falla el seek. `startCurrent(... playing: false)` también puede llegar a ese manejador si el motor ya estaba listo y el archivo no se puede abrir. En `handleError` (641), el intento con la siguiente pista usa siempre `startCurrent(at: 0, playing: true)`.

Condición: cola con otra pista utilizable, reproducción pausada y archivo actual ausente/ilegible al buscar posición o reiniciar la preparación. La intención de pausa no se transmite a la recuperación.

Corrección: conservar intención de reproducción y tipo de operación al manejar el error. Informar qué archivo no se pudo reproducir. El límite existente de un recorrido de la cola evita un bucle infinito y se debe mantener.

Aceptación: seek estando pausado sobre un archivo retirado, archivo corrupto al avanzar, todos los archivos ilegibles y cancelación de una preparación pendiente.

### A07 · P1 · Tipografía y accesibilidad no son uniformes entre SwiftUI y UIKit

**Código:** `ThemedRoot` aplica `fontDesign`, negrita y legibilidad a SwiftUI. `NativeSongTableView` asigna UIFont de 16, 13,5 y 11 puntos, y usa filas de 70/62 puntos. No recibe las preferencias `typeface`/`boldText` ni configura escalado automático de esos labels. La grilla usa algunos `preferredFont`, pero tampoco recibe el diseño de fuente de amp y no tiene un puente completo de actualización de tipografía.

Efecto: cambiar estilo de fuente o negrita en Settings no se aplica de forma equivalente a las celdas nativas. Las filas de Songs no siguen un modelo coherente de Dynamic Type. Usar fuente del sistema no significa que el tamaño o la preferencia de legibilidad estén sincronizados.

Corrección: un snapshot de tipografía compartido, UIFontDescriptor con el diseño correspondiente, UIFontMetrics y métricas de fila que acomoden texto escalado. Preservar las posiciones de los iconos de la barra inferior; no cambiar navegación para resolver el texto de las listas.

### A08 · P2 · El índice alfabético permanece en órdenes que no son alfabéticos

**Código + ejemplo reproducible:** `AllSongsView` habilita la barra por cantidad de filas/anclas, no por orden elegido. Al construir anclas, artista/álbum tienen ramas propias y los demás órdenes usan el título. La precarga en `LibraryStore` y la grilla de álbumes también construyen anclas para órdenes no alfabéticos.

En una lista cronológica `Zulu, Alpha, Zebra, Beta`, las posiciones de A/B/Z son 1/3/0. La barra recorre posiciones no monotónicas y Z aparece en dos zonas separadas. No representa secciones continuas de esa lista.

Corrección: habilitar un índice coherente con el agrupamiento real; para fecha/reproducciones, ocultar el alfabeto o elegir otro índice explícito. Verificar además Z–A. El numeral ya está al principio del alfabeto en el código actual: no corresponde volver a reportar ese problema como si siguiera pendiente.

### A09 · P2 · La caché de carátulas puede quedar antigua tras una edición externa

**Código:** `ArtworkLoader` identifica memoria y misses con ruta/tamaño de miniatura/revisión interna. La caché de disco sí añade tamaño/mtime, pero se consulta después de la memoria y del registro de misses. La revisión cambia en `forget(path:)`; las ediciones internas conocidas lo llaman. El scanner no invalida esas claves por cada archivo cuyo contenido/mtime cambió externamente.

Condición: carátula o ausencia de carátula ya cacheada; después se reemplaza/edita el archivo por fuera de los flujos internos conservando su ruta. Un rescan puede actualizar la canción sin obligar a releer su imagen en esa sesión.

Corrección: invalidación por huella de archivo en las fronteras apropiadas; actualizar de forma coordinada portada, paleta, thumbnails y snapshot del widget. No eliminar todas las cachés en cada tick ni perjudicar la precarga existente. Probar carátula nueva, sustitución y retirada de imagen manteniendo ruta.

### A10 · P2 · Hay textos nativos que evitan la localización de amp

**Código:** la grilla recibe textos como `No <category> found.` construidos en inglés en `EntityCategoryView`. `NativeSongCell` asigna `Selected` / `Not selected` directamente a `accessibilityValue`. El sistema de traducción de amp usa `L(...)`; asignar un String a UILabel no aplica automáticamente ese catálogo.

Corrección: claves completas con parámetros, estados accesibles localizados y actualización al cambiar idioma. Revisar también los textos dinámicos de confirmación/errores. No traducir nombres de canciones/artistas/álbumes del archivo.

### A11 · P2 · Un timeout del intent del widget se devuelve como éxito sin ejecutar la acción

**Código:** `WidgetShared/AmpPlaybackIntent.swift:25–29` espera hasta 200 intervalos de 50 ms a `restoreFinished`. Si no está listo, devuelve `.result()` sin ejecutar Play/Pause/Next y sin indicar timeout.

Condición: restauración suficientemente lenta durante una ejecución del intent. No se afirma que este sea el origen de todos los casos de widget oscuro o de firma; la conservación de la última entrada válida ya está implementada en `PlayerWidgetArchive`.

Corrección: resultado/diagnóstico explícito y comprobación del estado final del comando, conservando `openAppWhenRun = false`. No abrir la app como solución automática. Validar con el perfil de firma real, app suspendida/terminada, dispositivo bloqueado y primera apertura tras reinicio.

### A12 · P2 · El feedback de algunas operaciones es incompleto

**Código:** `LibraryStore.importFiles` copia en segundo plano, informa nombres fallidos y rescanea, pero no expone progreso/cantidad/estado de importación a la UI. `RootView.fileImporter` solo maneja success; errores distintos de cancelación quedan sin una explicación propia. `MarksSheet` informa fallo al añadir, pero renombrar/eliminar un marcador usa `try?`.

Corrección: separar cancelación, error y éxito; estados breves y consistentes de operaciones, con errores recuperables. Para Files, estudiar staging oculto + publicación final, como ya hace la ruta de transferencia, para que un archivo grande a medio copiar no se indexe temporalmente como definitivo. No se ha demostrado corrupción de una importación por este hecho: es un caso de integración a probar.

### A13 · P2 · El texto de Wi-Fi no describe con precisión su ciclo de vida

**Código:** la sesión foreground está diseñada y probada para no caducar mientras amp permanece abierto. El store la conserva al cambiar de página y la cierra en background, Stop o pérdida de red. La UI contiene «left the screen», que puede confundirse con salir de esa página, y estados heredados de idle timeout que el watchdog actual no genera.

Corrección: explicar «amp pasó a segundo plano» y que una transferencia iniciada sigue activa al navegar dentro de amp. Mostrar estado de sesión accesible y eliminar/ajustar textos obsoletos. **No introducir de nuevo un timeout de pared que interrumpa subidas largas**: contradiría el comportamiento foreground actual.

### A14 · P2 · La documentación de uso y pruebas quedó atrás respecto a la app

**Comprobado:** README todavía describe enlaces de widget que abren amp para ejecutar acciones; el intent actual pretende control en background sin abrir UI. Usa `amp.ipa` como nombre único aunque la entrega actual utiliza también `amp-v<versión>.ipa`. `docs/PERFORMANCE.md` conserva comandos Erhu.xcodeproj/ErhuTests y una descripción de controles/animaciones que no corresponde a la navegación fija actual.

Corrección: actualizar instrucciones comprobadas de instalación, widgets, compilación y rendimiento; distinguir nombres heredados por compatibilidad/licencia de comandos que el usuario realmente debe ejecutar. Conservar créditos y avisos originales. No hacer un reemplazo indiscriminado de «Erhu» en claves o documentos legales.

## Q01 · Validación histórica: incidencias pendientes de clasificar

Se consultó el run **46030336893**, revisión `3068d4e`: build y publicación correctos, validación de interacción fallida. El log marca:

- `testPlayerTitleScrollsToAnOffscreenSong`, líneas 331/336: el switch de háptica seguía ofreciendo valor 1 después del gesto y del relanzamiento. Esto demuestra un test fallido, **no distingue por sí solo** entre persistencia, targeting del switch o interferencia de UI.
- `testUnifiedNavigationKeepsSearchWhenToolsCloseAndAppReturns`, línea 416: no encontró la tecla `a` usada para medir el teclado. Es una dependencia frágil del test respecto al teclado/árbol AX, no una prueba suficiente de que la navegación real esté rota.

El run **46174236741**, revisión `0709529`, fue cancelado: no se cuenta como regresión ni como validación completa. El éxito de 43 comprobaciones de navegación/render del run **45941164619** corresponde a una revisión anterior; no certifica todos los cambios posteriores de Songs.

Acción: aislar los casos, conservar las aserciones de comportamiento y evitar dependencias de una tecla concreta. Obtener una validación actual de los encabezados y listas nativas. Una IPA que compila y se publica no equivale a una suite completa verde; la condición de desarrollo/verificación debe quedar visible.

## Casos que requieren comprobarse en dispositivo

Estos no se suman a los hallazgos anteriores como «errores demostrados»:

| Caso | Motivo de revisión | Qué comprobar |
|---|---|---|
| Encabezados SwiftUI dentro de controllers nativos | Se crean UIHostingController nuevos y no hay propagación explícita de todo el entorno de amp; la paleta por defecto es oscura | Tema claro/carátula/importado, idioma, RTL, negrita, foco de búsqueda y contrates del header. Confirmar comportamiento de herencia en el iOS concreto antes de atribuir una causa |
| Liquid Glass fijo y transiciones | Dependen de geometría nativa y de iOS | Reposo, pulsación/arrastre, teclado, menú superpuesto, rotación, tamaños admitidos y Reduce Transparency; los cuatro centros deben permanecer inmóviles |
| Acciones rápidas del icono | Esperan restauración del player; la biblioteca existente se carga de forma síncrona, pero la primera indexación de archivos puede estar pendiente | Arranque frío/caliente; catálogo guardado y carpeta aún sin indexar; idioma y entrada a Wi-Fi. No atribuir una carrera genérica a toda biblioteca ya indexada |
| Preview de búsqueda y cola | En All se pueden mostrar solo seis canciones antes de See all | Decidir qué cola promete tocar una canción de ese preview, y comprobar coherencia con Songs y Continuous Playback |
| Selecciones que sobreviven a filtros | AllSongs conserva IDs seleccionados al cambiar consulta/filtros | Dejar claro cuántos elegidos están fuera del filtro y confirmar exactamente la lista a borrar; no declarar una pérdida ya ocurrida |
| Letras, metadatos y rollback | Hay tareas por pista, backups y guardados de origen distinto | Cambiar de pista durante lookup/escritura, modo offline, rate limit, escritura interrumpida y Revert. Respetar descargas explícitas y offsets por versión de letra |
| Portadas por canción frente a portada de álbum | `thumbnailURL` puede escoger la primera portada del álbum mientras Now Playing usa el archivo actual | Verificar si esa consistencia por álbum es intencional; si no, preferir portada de pista y fallback solo cuando falta |
| Rendimiento y almacenamiento | Carga inicial de catálogo síncrona; decoding PCM, modelos y backups consumen recursos distintos | Instruments en bibliotecas grandes; arranque, scroll, background, temperatura, memoria y tamaño de caches/backups. No confundir una medición sintética con batería real |

## Partes útiles que conviene preservar

- Borrado de archivos con límite de carpeta, rechazo de links/directorios, confirmación y reporte de fallos por archivo. La auditoría no propone debilitar estas comprobaciones.
- Compartir mediante copia temporal privada (`PreparedAudioShare`), evitando que un receptor cambie el original.
- Dos decks en un solo reloj de audio, scheduling por host time y automatización por muestra. Las limitaciones de AutoMix no justifican sustituirlos por temporizadores de UI.
- Letras con fuentes identificadas, fallback explícito, descargas diferenciadas de caché y offsets por canción/versión.
- Backups y verificación de escrituras de Fix Tags; deben conservarse mientras se desarrolla gestión de espacio y recuperación.
- Caché del widget con última entrada válida, carátulas versionadas y publicación de metadata después de escribir su imagen.
- Transferencia con sesión explícita, emparejamiento/token, límites y cierre en background. La permanencia foreground está sustentada por tests, no es automáticamente un defecto.
- VYBE local basado en metadatos/letras; no se debe presentar como si ya analizara acústicamente el audio para AutoMix. Esta revisión cubre sus límites e integración, no un nuevo entrenamiento o benchmark de relevancia.

## Relación con las auditorías anteriores

Los ocho hallazgos del motor Smart Blend y los conflictos de estado/reset de Settings siguen en sus documentos propios. Deben aparecer en un backlog común con vínculos, no duplicarse como bugs distintos en cada pantalla. Un estado como «Tempo Sync» o «transiciones activas» debe derivarse de capacidad y estado efectivo del motor, independientemente de dónde quede su selector.

## Orden recomendado de corrección

1. **Datos y transporte:** A01–A06. Estados de persistencia, escaneo completo, identidad ante movimientos, temporizador y preservación de la intención de pausa. Acompañar cada corrección con una prueba de fallo controlado.
2. **Coherencia transversal:** A07–A12 y las incidencias Q01. Tipografía nativa, localización, índice, cachés y feedback. Validar los casos visuales y los flujos reales antes de modificar dimensiones o animaciones por hipótesis.
3. **Settings:** aplicar la estructura propuesta reutilizando comportamientos ya fiables y estados efectivos. Preservar todos los valores y rutas compatibles.
4. **AutoMix nuevo:** integrar por fases el analizador, planes y stretching con las pruebas auditivas descritas en su investigación. No añadir una promesa de sincronía antes del procesamiento real.
5. **Pulido y documentación:** A13–A14, guías de funciones del sistema y decisiones de UX pendientes. Algunas correcciones de texto pueden acompañar su cambio funcional correspondiente.

Esta secuencia no exige un rediseño general de amp. Tampoco implica que toda mejora opcional tenga que bloquear una corrección crítica.

## Reproducir la evidencia de esta revisión

```sh
python3 Tools/app_audit/probes.py --output docs/research/app-audit-probes.json
python3 -m unittest discover -s Tools/tests
```

El primer comando usa SQLite en memoria, comprueba fragmentos de los guards relevantes y registra hashes de los archivos analizados. El ejemplo del temporizador es un modelo de eventos, el del índice es una ilustración de anclas y el de movimiento usa SQL real con un port del hash. Ninguno sustituye la ejecución del motor iOS. El segundo ejecuta 10 pruebas existentes de herramientas de publicación/reporte, **no diez pruebas de la app**.

La revisión se conserva como documentación y laboratorio; no se ha generado otra IPA ni aplicado aún el nuevo Settings o estas correcciones funcionales.
