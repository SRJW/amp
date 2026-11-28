# Auditoría de Settings y propuesta de reestructuración de amp

28 de noviembre de 2026 · Base auditada: `0709529`. Se incorporaron también las acciones rápidas del icono y el cambio de nombre de All Songs a Songs. Los archivos centrales de Settings y audio permanecen iguales a `74d6c2e`.

Alcance: inventario del código de Settings, preferencias persistidas, accesos contextuales, widget, mezcla, audio y navegación. Es una **auditoría técnica y de arquitectura de información**, no un estudio de uso con participantes ni una medición de frecuencia de uso. Las prioridades de presencia son recomendaciones basadas en tareas e impacto; deben contrastarse con pruebas de descubrimiento. Esta entrega no cambia pantallas ni valores guardados.

## 1. Diagnóstico

El problema principal no es la falta de opciones: la jerarquía mezcla apariencia, herramientas, comportamiento y diagnóstico. Algunas funciones distintivas de amp están enterradas mientras categorías genéricas se repiten. También existen controles cuyo nombre no describe su alcance real.

La raíz actual tiene **nueve enlaces en cuatro grupos**. `SettingsPageRoute` contiene diez rutas de página; el ecualizador es además una herramienta externa a ese enum. `SettingsView.swift` concentra **1.580 líneas**, incluyendo componentes genéricos, páginas, previews y bindings de reproducción. No hay búsqueda de ajustes en esa vista. Esto no demuestra un problema de rendimiento, pero sí aumenta el coste de mantener destinos y responsabilidades coherentes.

Conviene conservar lo que ya funciona: preferencias persistidas con valores por defecto compatibles, separación de `SoundStore` y `TransitionSettingsStore`, vistas compartidas para herramientas, idiomas, tipografía del sistema, preview de fondo y rutas tipadas. Mover una opción no requiere reemplazar esos almacenes.

## 2. Mapa actual verificado

```text
Settings
├─ Personalize
│  ├─ Themes & Appearance
│  │  ├─ Tema del sistema/claro/oscuro/carátula + temas importados
│  │  ├─ Importar/eliminar tema activo
│  │  ├─ App font; Bold text; Glass surfaces
│  │  └─ Now Playing → Player background
│  │     ├─ Estilos de fondo y preview
│  │     ├─ Cápsula de navegación, colores y opacidad de controles
│  │     ├─ Fundido, blur, detalle, intensidad, saturación y tinte
│  │     ├─ Los cinco botones configurables del reproductor
│  │     └─ Restaurar fondo [también restaura esos cinco botones]
│  └─ Language
├─ Sound
│  ├─ Playback
│  │  ├─ Continuous Playback [continuar desde Search hacia All Songs]
│  │  ├─ Song Transitions; estilo; duración
│  │  ├─ Reglas de cambio automático/manual; reset global
│  │  └─ Waveform [estática o desplazamiento]
│  ├─ Audio → desconexión/reconexión de auriculares + Bit-Perfect
│  ├─ Audio & Equalizer → herramienta Equalizer
│  └─ Visualizer → estilo, sensibilidad, suavizado, movimiento y abrir visor
├─ Library
│  ├─ Music Library → carpeta, háptica alfabética, rescan y recuentos
│  └─ Metadata & Artwork → herramientas de etiquetas/carátulas
└─ About
   └─ About amp
      ├─ Versión/build/release y descripción
      ├─ Home Screen widget [instrucciones, estado App Group, refrescar]
      ├─ Privacidad
      ├─ Créditos, introducción, GitHub, descargas y soporte
      └─ Updates
```

Fuera de Settings: personalizar categorías de Library; ordenar canciones/álbumes; importar por Files o Wi-Fi; reglas por álbum/playlist en Transition Studio; búsqueda/descarga/ajuste temporal de letras por canción; temporizador; opciones rápidas del visualizador; configuración de cada widget en iOS y acciones rápidas al mantener pulsado el icono de amp. No todo debe trasladarse a Settings: hay acciones que pertenecen al contenido que modifican.

## 3. Hallazgos priorizados

Prioridad P0: control engañoso o conflicto de alcance. P1: descubrimiento y agrupación importantes. P2: coherencia, mantenimiento y refinamiento.

| ID | Prioridad | Evidencia actual | Problema | Corrección propuesta |
|---|---|---|---|---|
| S01 | P0 | `PlaybackSettingsView.transitionsEnabledBinding`, líneas 1315–1343 | «Song Transitions» en Off conserva `masterEnabled = true` y desactiva solo `defaultChoice`; siguen reglas por colección | Llamar a este estado «Transición predeterminada» y mostrar excepciones; ofrecer «Suspender todas» solo si realmente controla master |
| S02 | P0 | `AudioSettingsView`, `PlayerController.reevaluateTransition` | Bit-Perfect evita las mezclas aunque Settings aún muestre el modo configurado | Mostrar configuración y estado efectivo, con razón y enlace a salida de audio; conservar la preferencia para cuando se desactive el bypass |
| S03 | P0 | `PlayerBackgroundSettingsView`, `AppNavigationBarContent` | La opción y el preview de cápsula en Now Playing contradicen la rama nativa actual, que se desvanece por completo en el reproductor | Retirar el control del diseño actual o declarar disponibilidad real; corregir preview. Conservar la clave histórica al decodificar sin volver a activar la cápsula |
| S04 | P1 | `PlayerWidgetStatusSettings()` dentro de `AboutSettingsView`, línea 1138 | Widget y sus variantes parecen una función secundaria de «Acerca de» | Entrada visible «Widgets y controles del sistema», con previews e instrucciones por variante |
| S05 | P1 | «Action buttons» dentro de Player background, línea 612 | Cambiar acciones no es modificar un fondo | Now Playing → Botones y acciones, con preview de los cinco slots |
| S06 | P1 | Reset de fondo, líneas 639–642 | «Restore background defaults» también borra la selección de botones | Separar ambos resets; cada uno explica su alcance y conserva el otro grupo |
| S07 | P1 | Raíz, líneas 42–45 | «Audio» y «Audio & Equalizer» se solapan semánticamente; el segundo lleva a la misma herramienta accesible desde la barra | Un padre «Sonido y salida» con salida/dispositivos y acceso al ecualizador existente |
| S08 | P1 | Waveform en Playback, Visualizer en Sound | Dos comportamientos visuales del reproductor se buscan en sitios distintos | Reunir en Now Playing, distinguiendo forma de onda y visualizador a pantalla completa |
| S09 | P1 | `AboutSettingsView` → Updates, línea 1167 | Actualizaciones quedan tras descripción, widget y enlaces | Acceso propio en raíz, valor de versión y badge solo cuando hay novedad real |
| S10 | P1 | `LibraryCustomizationView` existe fuera de Settings | Visibilidad/orden de categorías no se encuentran desde Music Library | Añadir acceso a la misma pantalla desde Biblioteca; mantener el atajo contextual |
| S11 | P1 | «Continuous Playback», líneas 1373–1379 | Su nombre sugiere reproducción sin pausas o recomendaciones; realmente continúa la selección de Search por All Songs | «Continuar después de una búsqueda», con explicación de Shuffle/Repeat |
| S12 | P1 | Mezcla inteligente usa el mismo control «Crossfade Duration» | Una duración fija se confunde con la futura decisión adaptativa por pareja | Duración fija para Fundido; «Automática» y límites orientativos para mezcla adaptativa, cuando el motor los implemente |
| S13 | P1 | `Restore crossfade defaults`, línea 1498 | Restaura todos los parámetros globales de transición, incluidos modos manual/automático | «Restaurar ajustes globales de transición» y resumen del alcance; no borrar reglas de álbum/playlist |
| S14 | P2 | Appearance muestra lista de temas antes de tipografía y Now Playing | Los temas importados pueden hacer crecer mucho la pantalla y esconder configuraciones distintas | Resumen de tema actual → selector/gestor; Now Playing tiene entrada propia |
| S15 | P2 | Font en Typeface; Bold en Display | Opciones de texto separadas sin necesidad | Agrupar diseño de fuente y negrita en «Texto», manteniendo opciones del sistema actuales |
| S16 | P2 | `VisualizerSettingsView` y menú de `VisualizerView` | Dos accesos al mismo ajuste son útiles, pero «Reduce motion» puede parecer global | Mantener un binding compartido y nombrar «Reducir movimiento del visualizador»; respetar aparte la preferencia global de iOS |
| S17 | P2 | Metadata Settings explica «keyless… No API keys are needed» | Detalle de implementación por delante de tarea y privacidad | Resumen orientado a buscar etiquetas/carátulas; proveedores y datos enviados en un detalle de privacidad |
| S18 | P2 | Widget muestra identificador de App Group incluso funcionando | El diagnóstico de firma ocupa espacio de configuración habitual | Estado simple visible; identificador y FlareStore dentro de «Diagnóstico» cuando se solicite o exista error |
| S19 | P2 | `SettingsLink` y `SettingsChoice` exigen minHeight 88 | Muchos enlaces y explicaciones hacen largas las páginas | Ajustar densidad de las filas de Settings según contenido/Dynamic Type, manteniendo targets accesibles; no tocar la geometría de la barra inferior |
| S21 | P2 | `LibraryCategory.title` ahora muestra «Songs», pero la descripción de Continuous Playback conserva «All Songs» | La nueva pantalla y el texto de ayuda nombran distinto el mismo destino | Actualizar el copy y sus traducciones a «Songs» sin cambiar la clave de categoría |
| S20 | P2 | `AppSettings.Stored.startSection` persiste; getter devuelve siempre `.library` | Valor heredado no representa una opción de inicio funcional | Documentarlo como legado; no crear un selector hasta que el comportamiento se implemente y valide |

Los conflictos de S01–S03 son más importantes que añadir colores o iconos nuevos: el usuario debe poder predecir qué cambiará al tocar un control.

## 4. Nueva raíz propuesta

Mantener **nueve entradas**, reorganizadas en tres grupos. La mayor presencia viene de que funciones importantes tengan una ruta clara y resumen de estado, no de hacer más grandes todas las tarjetas.

| Grupo | Entrada | Resumen dinámico sugerido |
|---|---|---|
| Música | Reproducción y transiciones | Mezcla inteligente / fundido / sin transición; excepciones activas |
| Música | Sonido y salida | EQ actual; salida directa solicitada/efectiva |
| Música | Biblioteca y archivos | Número de canciones; acceso a importar y gestionar |
| Tu amp | Now Playing | Fondo, botones, forma de onda y visualizador |
| Tu amp | Apariencia y accesibilidad | Tema actual; fuente; superficies de cristal |
| Tu amp | Widgets y controles del sistema | Diseños, estado y atajos de iOS |
| Tu amp | Idioma | Idioma elegido o «Sistema · Español» |
| Soporte | Actualizaciones | Versión instalada; disponible solo si se verificó una nueva |
| Soporte | Ayuda, privacidad y acerca de amp | Guía, datos, créditos y soporte |

Añadir búsqueda de ajustes arriba: «Buscar en ajustes». Indexar destinos y sinónimos, no canciones, archivos ni secretos de diagnóstico. «Crossfade», «automix», «mezcla», «SF Pro», «negrita», «carátula», «wifi», «widget» y «DAC» deben llevar al lugar correspondiente. Si una función está suspendida, el resultado explica por qué; no desaparece sin motivo.

No se han implementado esta raíz ni la búsqueda en esta entrega: son la propuesta concreta resultante de la auditoría.

## 5. Mapa completo de movimientos y responsabilidades

| Configuración/acción | Destino propuesto | Fuente de estado / criterio |
|---|---|---|
| Tema sistema/claro/oscuro/carátula | Apariencia → Tema | `AppSettings.theme` y customTheme activo |
| Temas importados, importar/eliminar | Apariencia → Administrar temas | Mismo almacén, no copiar JSON; permitir gestionar temas sin aplicarlos primero |
| Fuente y negrita | Apariencia → Texto | Mantener `.system/.rounded/.serif/.monospaced` y `boldText` |
| Superficies de cristal | Apariencia → Superficies | `glassEnabled`; explicar dependencia de iOS/Reducir transparencia |
| Idioma | Raíz → Idioma | `AppSettings.language`; conservar metadata musical original |
| Estilo y preview de fondo | Now Playing → Carátula y fondo | `playerBackground`; mismo renderer que el reproductor cuando sea posible |
| Fundido, blur, detalle, intensidad, saturación y tinte | Carátula y fondo → Ajustes avanzados | Guardar valores cuando se inhabiliten por estilo; el blur ya tiene una explicación útil que se debe conservar |
| Colores y opacidad de controles | Now Playing → Controles visuales | Separados de las acciones que ejecuta cada botón |
| Cinco botones de acción | Now Playing → Botones y acciones | `nowPlayingButtons`; preservar orden e IDs |
| Cápsula en Now Playing | Retirar del diseño nativo actual | No convertir un valor legado en una nueva decisión visual contraria al diseño acordado |
| Waveform estática/desplazamiento | Now Playing → Forma de onda | Misma clave `amp.player.waveformMode` |
| Visualizador: estilo, sensibilidad, smoothing y movimiento | Now Playing → Visualizador | `AppSettings.visualizer`; atajo existente abre esta misma configuración |
| Abrir visualizador | Acción contextual del reproductor y acceso desde su página | No es una preferencia persistida |
| Continuar desde Search | Reproducción → Cola | Renombrar por su efecto real |
| Transición global, estilo y duración | Reproducción → Transiciones | `TransitionSettingsStore`; duración contextual al modo |
| Reglas automáticas/manuales, cambio manual corto | Transiciones → Opciones avanzadas | Conservar independencia y valores anteriores |
| Reglas por álbum/playlist/pareja | Transition Studio contextual | Settings resume prioridad y facilita llegar; no expone toda la biblioteca como una lista de switches |
| Pause on Disconnect / Resume on Connect | Sonido y salida → Auriculares | `AppSettings`; no reanudar después de pausa manual |
| Bit-Perfect | Sonido y salida → Salida directa | Mostrar intención y estado real de ruta/DSP; no prometer que solicitar sample rate pruebe salida bit-perfect |
| EQ, presets y bandas | Sonido y salida → Ecualizador | La misma `EqualizerView` y `SoundStore` que la barra; no crear una segunda copia de presets |
| Carpeta de música y rescan | Biblioteca y archivos | `LibraryStore`; recuentos como información, no controles falsos |
| Importar Files / Wi-Fi | Biblioteca → Añadir música | Acceso a herramientas existentes; conservar menú actual |
| Orden/visibilidad de categorías | Biblioteca → Personalizar biblioteca | Mismas claves de `LibraryCustomizationPreferences` |
| Háptica alfabética | Biblioteca → Navegación alfabética | Misma clave `SongAlphabetPreferences`; no confundir con vibración global del iPhone |
| Orden de canciones/álbumes | Cada vista de colección | Es contextual; opcional enlace informativo desde Biblioteca, sin un segundo selector global contradictorio |
| Auto Fix Tags / Artwork Fetcher | Biblioteca → Etiquetas y carátulas | Herramientas existentes; acciones de escritura con revisión propia |
| Letra elegida, descargar/eliminar, incrustar y offset | Menú de letras de esa canción | Mantener alcance canción + versión de fuente en `LyricsTimingPreferences` |
| Información general sobre letras | Now Playing → Letras, si se añade esta página | Guía y acceso contextual; no inventar un offset global para reemplazar los ya guardados |
| Temporizador, marcador y acciones sobre la canción | Reproductor/menú contextual | Son acciones de sesión/contenido, no configuración general |
| Modelos de widget | Widgets → Diseños e instrucciones | Configuración por instancia de WidgetKit, no un picker global ficticio |
| Estado de compartición y refrescar widget | Widgets → Estado | `PlayerWidgetStorage` y snapshot; ID de App Group en detalle avanzado |
| Información de controles del sistema | Widgets y controles del sistema | Lock Screen/centro de control como funciones del sistema; mostrar solo capacidades reales |
| Acciones rápidas del icono | Widgets y controles del sistema → Atajos de iOS; ejecución desde el icono | Ya existen Aleatorio, Buscar, Favoritos y Wi-Fi. Actualmente son una lista fija, no hay selector de orden/acciones persistido |
| Versión, comprobación y descarga | Actualizaciones | `ReleaseChecker` existente, conservar stamp de amp y estado de error real |
| Guía, privacidad, GitHub, soporte y créditos | Ayuda, privacidad y acerca de | Créditos y diagnósticos con menor presencia que tareas frecuentes |

## 6. Reproducción: resolver el alcance antes de mover las filas

El modelo ya distingue `masterEnabled`, `defaultChoice`, modo automático, modo manual y reglas de colección/pareja. La UI debe expresar esa misma distinción.

Propuesta de estados visibles:

- **Transición predeterminada:** sin mezcla / fundido / mezcla inteligente. Afecta a lo que no tiene una regla propia.
- **Reglas personalizadas:** aviso/enlace cuando hay ajustes por álbum o playlist.
- **Suspender todas las transiciones:** acción global explícita si se decide exponer `masterEnabled`; el nombre deja claro que incluye personalizadas.
- **Estado efectivo:** puede estar suspendido por salida directa, repeat-one, A–B u otra restricción, sin borrar la selección guardada.
- **Cambios manuales:** conservar la elección independiente; no esperar al análisis musical al pulsar Siguiente.

La futura mezcla adaptativa necesita esta página, pero no conviene publicar controles de frase, pitch, stems o «sincronía perfecta» sin motor y pruebas que los respalden. Mientras Smart Blend no haga stretching real, el texto debe describir su capacidad actual. Ver [la auditoría de AutoMix](apple-music-automix.md).

## 7. Widgets: visibilidad sin un selector que no funcione

El código ya contiene `AmpWidgetConfiguration.style` con tres valores y un widget `AppIntentConfiguration`. También mantiene widgets compact e immersive con `StaticConfiguration` como alternativas de galería cuando la edición de intents no está expuesta. No hay que reemplazar esa compatibilidad.

La función nueva `HomeScreenQuickActions.swift` registra además cuatro accesos al mantener pulsado el icono: Shuffle All, Search, Favorites y Wi-Fi Transfer. Merece una explicación breve en esta misma categoría, conservando su ejecución contextual y sin inventar personalización aún no implementada.

La nueva página mostraría tres previews con los botones circulares de amp, instrucciones para añadir/editar y un estado sencillo. La elección de un widget existente pertenece a su configuración por instancia en iOS: un selector dentro de amp no debe afirmar que ha cambiado todos los widgets si no existe ese mecanismo. La página puede ayudar a elegir e indicar el siguiente paso exacto.

Diagnóstico progresivo: «Datos compartidos disponibles» en uso normal; problema con explicación útil y detalle de App Group/firma bajo demanda. «Refrescar» solicita actualización, sin prometer que iOS vuelva a renderizar inmediatamente fuera de su presupuesto.

## 8. Funciones nuevas que no deben confundirse con opciones ya existentes

- **Búsqueda de Settings:** no existe hoy en esta pantalla; requiere índice de destinos, localización y navegación a secciones.
- **Almacenamiento y cachés:** una página futura puede ser útil, pero primero necesita tamaños fiables y operaciones separadas para temporales, análisis, carátulas y descargas elegidas. Limpiar caché no debe borrar música, letras guardadas expresamente o ediciones.
- **Notificaciones de versiones:** lo verificado es `ReleaseChecker.checkOnOpen()` y avisos dentro de la app. No hay en esa ruta una garantía de notificaciones remotas en segundo plano. No añadir un switch «avisar instantáneamente» sin servicio, permisos y comportamiento real de iOS que lo sustenten.
- **Privacidad y proveedores configurables:** hoy hay texto y herramientas; un interruptor offline/global nuevo tendría que aplicarse realmente a todos los servicios y explicar su alcance.
- **Backup/restauración:** deseable estudiar aparte; no se ha encontrado aquí una función global ya expuesta que se pueda «mover» sin desarrollarla.

Estos elementos pueden entrar en el roadmap, pero no son requisitos para corregir el orden de las opciones actuales.

## 9. Estructura de código propuesta

Extraer páginas de `SettingsView.swift` por responsabilidad, conservando vistas y bindings existentes antes de rediseñar controles:

```text
Settings/
  SettingsHomeView.swift
  SettingsRoute.swift
  SettingsComponents.swift
  SettingsSearchIndex.swift             [nuevo, fase posterior]
  PlaybackSettingsView.swift
  NowPlayingSettingsView.swift
  PlayerBackgroundSettingsView.swift
  AudioOutputSettingsView.swift
  LibrarySettingsView.swift
  AppearanceSettingsView.swift
  WidgetSettingsView.swift
  UpdatesSettingsView.swift
  HelpAndPrivacySettingsView.swift
```

El esquema de búsqueda puede tener IDs estables, título, sinónimos, destino, alcance y disponibilidad. No debe crear otro almacén de preferencias ni convertir todos los bindings en un sistema genérico de tipos borrados. La autoridad sigue en los stores actuales.

Compatibilidad: `.appearance`, `.playback`, `.audio`, `.library`, `.playerBackground` y `.about` deben seguir resolviendo durante la transición. Por ejemplo, `.audio` puede conducir a Sonido y salida; `.about` a la información de app; las actualizaciones obtienen una ruta explícita y se actualiza el banner de Library. Preservar identificadores usados por tests, como `settingsAudio`, `settingsMusicLibrary`, `settingsBoldText`, `settingsPlayerBackgroundEntry`, `pauseOnDisconnectToggle` y `songTransitionsToggle`, ajustando su semántica con cuidado cuando cambie de verdad el alcance.

Persistencia existente a conservar: `settings.json`, `sound.json`, el JSON de transiciones de `TransitionSettingsStore`, preferencias de waveform/categorías/háptica y `lyrics-timing.json`. Reorganizar UI no justifica resetear esos archivos ni cambiar bundle ID/App Group. Las claves heredadas se conservan al decodificar mientras haya compatibilidad pendiente.

## 10. Orden de ejecución recomendado

Antes de esta reestructuración, revisar los bloqueos transversales de [la auditoría del resto de amp](app-wide-audit.md), especialmente persistencia, identidad de archivos, transporte y tipografía nativa. Cambiar la ubicación de un control no resuelve esos comportamientos.

1. **Veracidad y resets:** corregir S01–S03, separar restauraciones y distinguir configuración/estado efectivo. Sin tocar las preferencias del usuario por migración de UI.
2. **Reubicar funciones existentes:** entrada de Now Playing, botones separados, widgets fuera de About, sonido unificado, waveform/visualizador juntos y enlace a personalizar Library. Mantener accesos contextuales.
3. **Extraer páginas/componentes:** separar el archivo grande sin duplicar bindings, rutas o stores. Mantener tests de navegación y estados.
4. **Actualizaciones y ayuda:** acceso visible, badge real, guías/privacidad y diagnóstico progresivo.
5. **Búsqueda y capacidades nuevas:** después del inventario estable y de comprobar rutas. Integrar controles de AutoMix por capacidad real del motor, no por promesas de la investigación.

Puede combinarse la extracción con las reubicaciones, pero el diseño propuesto debe conservar el comportamiento durante cada incremento. No se requiere alterar el minirreproductor, la barra inferior, sus animaciones o las coordenadas de los cuatro iconos.

## 11. Validación de la futura reestructuración

- Prueba de descubrimiento por tareas: encontrar widgets, cambiar cinco botones, desactivar todas las mezclas, volver a habilitar una preferencia tras Bit-Perfect y localizar actualizaciones. Medir aciertos, dudas y tiempo; no inferirlos del número de taps solamente.
- Comparar antes/después la persistencia de todos los campos de `AppSettings.Stored`, el EQ, transiciones, waveform y categorías. Reorganizar páginas debe producir cero cambios de valor por sí solo.
- Verificar precedencias: global off/default off/override, álbum/playlist, automático/manual y bypass; labels y estado efectivo deben coincidir con el motor.
- Restaurar fondo no cambia botones; restaurar botones no cambia fondo; restaurar transiciones globales no borra las reglas de colecciones.
- Buscar sinónimos lleva al mismo destino que navegar; resultados de funciones indisponibles explican la causa.
- Widget por instancia conserva su estilo; los tres tipos siguen en galería y el diagnóstico no sustituye permisos ausentes.
- Modo claro/oscuro/carátula, temas importados, fuente del sistema y sus diseños, negrita, Dynamic Type grande, VoiceOver, Reduce Motion y Reduce Transparency.
- Menú, navegación de regreso, Wi-Fi → Settings, teclado de búsqueda y acceso desde banner de actualización. Medir que la barra inferior conserva sus coordenadas.

Estas son pruebas de aceptación propuestas. Esta auditoría se ha realizado leyendo rutas, bindings y stores; no se ha presentado como una sesión de usabilidad ni como una interfaz ya reorganizada.

## Código principal revisado

- `Amp/Features/Settings/SettingsView.swift`: raíz (28), Appearance (245), Player background (444), Visualizer (980), Library (1040), Metadata (1095), About (1113), widget (1174), Audio (1250), Playback (1305).
- `Amp/Core/Settings/AppSettings.swift`, `SettingsStore.swift`, `PlayerBackgroundSettings.swift`, `AppTypeface.swift`, `ReleaseChecker.swift`.
- `Amp/App/AppBottomBar.swift`, `AppRouter.swift`, `RootView.swift`, `HomeScreenQuickActions.swift` y `ToolView.swift`.
- `Amp/Features/Library/LibraryCustomizationView.swift`, `LibraryPages.swift`, `AllSongsView.swift` y `SearchView.swift`.
- `Amp/Features/Settings/EqualizerView.swift`, `ReleaseCheckView.swift`.
- `Amp/Core/Playback/PlaybackPreferences.swift`, `PlayerController.swift`, `Amp/Core/Model/Transition.swift`.
- `Amp/Features/Player/LyricsPanel.swift`, `Amp/Core/Lyrics/LyricsTimingPreferences.swift`.
- `AmpPlayerWidget/AmpPlayerWidget.swift`.
