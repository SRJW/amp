# AutoMix de Apple Music: investigación y diseño para amp

Investigación: 28 de noviembre de 2026. Código auditado: `0709529` (los componentes de audio analizados no cambiaron respecto a `74d6c2e`).
Alcance: fuentes públicas de Apple, bibliografía técnica de análisis musical, inspección del motor de amp y cálculos reproducibles. **Este documento es un diseño de implementación; no modifica el motor de reproducción ni demuestra paridad con Apple.**

## 1. Qué está confirmado y qué sigue siendo privado

| Afirmación | Evidencia | Consecuencia para amp |
|---|---|---|
| AutoMix usa beat matching y time stretching | Apple Newsroom y página de Apple Music [S1, S2] | Hace falta sincronización temporal real, además de ganancias |
| Decide el tipo de transición según la música | Guía del iPhone [S3] | No aplicar la misma mezcla a todas las parejas |
| Puede eliminar silencios o elegir un crossfade sencillo | Guía del iPhone [S3] | El resultado correcto puede ser una mezcla sencilla |
| Álbumes y algunos géneros pueden reproducirse sin transición | Guía y artículo de soporte [S3, S4] | Preservar continuidades intencionales y tener una salida conservadora |
| La transición dinámica se orienta a contenido de la suscripción de Apple Music | Soporte [S4] | No es un servicio de análisis universal de archivos locales |
| El contenido subido desde la biblioteca y las compras descargadas de iTunes pueden no recibir mezcla dinámica | Soporte [S4] | Reemplazar AVAudioEngine por MusicKit no soluciona el caso de amp |
| AutoMix y Crossfade no están disponibles con Hi-Res Lossless en Apple Music | Soporte [S4] | Restricción del producto de Apple; no prueba que sea imposible procesar PCM de alta resolución en amp |
| MusicKit documenta `.none` y crossfade, incluida duración configurable | API pública `MusicPlayer.Transition` y `ApplicationMusicPlayer.transition` [S5] | No encontré un selector público `.autoMix` ni acceso al analizador de Apple para el motor local |

El artículo de soporte consultado está publicado el 12 de noviembre de 2026. Las restricciones pueden variar con versiones futuras; no extrapolar artículos de betas de 2025 a todas las plataformas actuales.

Apple no publica en estas fuentes los pesos de sus modelos, rejillas de beats, reglas de selección de frases, curvas exactas, umbrales, metadatos internos del catálogo, algoritmo concreto de stretching, ni su reparto entre análisis previo, dispositivo y servicios. Tampoco documenta aquí separación de stems, reconocimiento de voces o mezcla armónica. Esas técnicas pueden servir en una implementación propia; **no son hechos demostrados sobre el código de Apple**. El término «intelligence» tampoco identifica por sí solo un LLM ni exige introducir uno en amp.

## 2. Qué significa técnicamente una mezcla de ese tipo

Un crossfade responde «cómo cambio el volumen». Un mezclador adaptativo también responde «si debo mezclar, dónde entrar, cuánto solapar y cómo conservar una relación musical entre los dos temas».

```mermaid
flowchart LR
    A[Archivos locales y cola] --> B[Análisis musical en segundo plano]
    B --> C[Beats, compases, energía y confianza]
    C --> D[Evaluación de la pareja]
    D --> E{Plan apropiado}
    E --> F[Gapless o corte natural]
    E --> G[Fundido adaptativo]
    E --> H[Mezcla sincronizada]
    H --> I[Tempo, cues, ganancias y EQ]
    F --> J[Motor con reloj de audio]
    G --> J
    I --> J
```

Esto describe una arquitectura propuesta para amp, no un diagrama interno publicado por Apple.

### 2.1 Detectar ataques, beats y primeros tiempos son problemas distintos

- Un ataque u onset es un cambio perceptible de energía/espectro. Una consonante vocal o una caja pueden producirlo.
- Un beat es una posición dentro de una pulsación musical estable. No todos los beats contienen un ataque fuerte.
- Un downbeat es el primer tiempo de un compás. No tiene por qué ser el golpe más fuerte.
- Una frase es una unidad estructural mayor; contar 8 beats desde un punto arbitrario no identifica una frase.

Para una base razonable: decodificación por bloques, señal de análisis reducida —por ejemplo 22.050 Hz—, STFT, novedad espectral multibanda y seguimiento de pulsos con continuidad temporal. Un punto de partida experimental es ventana de 2.048 muestras y salto de 256: unos 93 ms de ventana y 11,6 ms entre observaciones. Hay que compensar el centrado de ventanas al convertir detecciones a tiempo de archivo. Son parámetros iniciales propuestos, no parámetros de Apple.

Una novedad espectral simplificada usa diferencias positivas de magnitudes comprimidas: `sum(max(0, log(1+α·|X_actual|) - log(1+α·|X_anterior|)))`. Tiene información distinta a restar dos valores RMS. Conviene normalización local y evidencia en bandas de graves y agudos, evitando que un instrumento domine siempre el detector.

El BPM debe acompañarse de posiciones de beats y confianza. Las etiquetas BPM son una pista, no una rejilla: pueden estar equivocadas, representar la mitad/doble del tempo o no describir un final con rubato. La documentación de Essentia separa BPM, ticks, intervalos y confianza [S8]. El seguimiento de downbeats puede usar activaciones de redes y un modelo temporal; madmom documenta RNN + DBN/HMM y compases candidatos [S9]. Es una referencia técnica, no una dependencia ya adoptada.

Para detectar frases se necesita contexto: cambios de energía, textura, armonía, voces y repetición. No asumir siempre 4/4. Si el compás o el downbeat son ambiguos, reducir ambición en lugar de inventarlos.

### 2.2 Alinear el primer golpe no mantiene el tempo

Para A a 120 BPM y B a 128 BPM:

- Periodos originales: 500 y 468,75 ms.
- Si ambos comienzan juntos, el beat de índice 8 llega a 4.000 ms en A y a 3.750 ms en B: separación de 250 ms.
- En cuatro segundos B acumula 0,533 beats más que A.
- Para que B se reproduzca a 120 BPM durante el solapamiento: `rateB = 120 / 128 = 0,9375`.

Esto requiere stretching con pitch conservado. Un varispeed simple también baja la afinación; no ofrece el mismo resultado. Una vez desaparece A, B debe recuperar su velocidad natural suavemente. Restablecer `rate = 1` de golpe provoca un salto de tempo.

Si las velocidades varían, la posición de archivo es `sourceTime(t) = cue + integral(rate(u), du)`. La sincronía se evalúa con esa relación y con las rejillas, no solo con un BPM medio. También hay que actualizar waveform, letras, búsquedas de posición, duración restante, controles del sistema y reanudación.

### 2.3 Elegir puntos de mezcla musicalmente seguros

Evaluar varios candidatos de salida y entrada; puntuar duración disponible, estabilidad rítmica, cambio de energía, riesgo de solapar voces y cantidad de contenido que se omite. Preferir intros/outros instrumentales cuando hay evidencia; no equiparar «suave» con «prescindible».

Una posible función de coste combina error de fase, cambio de tempo, salto de sonoridad, conflicto vocal, discontinuidad estructural y cantidad de audio saltado. Sus pesos deben calibrarse con escuchas y un conjunto reservado de parejas. No existe evidencia pública para llamarlos «los pesos de Apple».

La tonalidad puede actuar como señal secundaria de compatibilidad cuando sea fiable. No debe obligar a cambiar la afinación ni a reordenar la cola. La separación de stems puede estudiarse después: agrega coste, memoria y artefactos, y no es necesaria para una primera mezcla sincronizada correcta.

### 2.4 Volumen, graves y picos

Las curvas equal-power `gA = cos(πt/2)` y `gB = sin(πt/2)` mantienen potencia aproximada con señales de igual nivel y no correlacionadas. No garantizan ausencia de clipping: para señales iguales y en fase su suma central llega a +3,01 dB. Señales con distinta sonoridad tampoco se igualan por usar esa curva.

Medir nivel local cerca de los cues, no solo pico de archivo. Usar sonoridad perceptual y true peak cuando el contexto sea suficiente; limitar el aumento de pistas silenciosas para no elevar ruido. EBU R128 explica LUFS y true peak, pero su referencia de −23 LUFS es de radiodifusión: no es un valor demostrado de AutoMix ni una obligación para amp [S10].

El intercambio de graves puede evitar dos bajos dominantes a la vez. Debe ser suave, programable y apropiado al material; aplicar siempre high-pass + bass swap puede adelgazar música acústica. Reservar margen y revisar la protección después del EQ. Un hard clip no sustituye a un limitador bien diseñado.

## 3. Auditoría concreta del motor de amp

La base aprovechable es considerable: dos decks en un `AVAudioEngine`, nodos programables con host time, automatización por muestra, reproducción gapless, precarga y análisis cancelable. Hay que ampliar esa base, no reemplazar la arquitectura por dos reproductores independientes o temporizadores de SwiftUI.

| Componente actual | Qué hace | Límite relevante |
|---|---|---|
| `SmartBlendAutoMix.swift`, `analyze` | Recorta extremos, estima pulsos y ajusta duración/cue | No crea ni aplica un mapa de velocidad |
| `detectPulse` | Autocorrelación de cambios positivos de RMS y picos | No es flujo espectral ni detector de downbeats |
| `compatibleBeatPeriodMs` | Admite diferencias de periodo de hasta 14 % directamente, 11 % en relaciones mitad/doble | Marca compatibilidad sin corregir la deriva durante el solapamiento |
| `alignIncomingBeatPhase` | Desplaza el cue entrante en un margen limitado | Alineación inicial aproximada; no lock temporal continuo |
| `quantizeDurationMs` | Busca múltiplos de 2, 4, 8, 12, 16 o 24 pulsos próximos a una duración | Multiplicar beats no detecta frases; la duración final se redondea al formato de settings |
| `SmartBlendAutoMixStore` | Últimos 15 s / primeros 8 s, 300/320 bins; 16 resultados en memoria | Ventanas insuficientes para estructuras largas; caché de pareja incompleta |
| `AudioEngine.swift` | Dos player nodes, stages, mixer y EQ | No hay nodo de stretching ni automatización de rate |
| `TransitionStageKernel.swift` | Ganancias y filtros sobre reloj de render | Útil para la nueva mezcla; debe recibir un plan temporal coherente |
| `PlayerController.swift` | Planificación, cancelación y entrada programada del siguiente tema | Publica `tempoMatched` aunque el audio no cambia de velocidad |
| `EqKernel.swift` | EQ y clamp de muestras si está activo y no es plano | El clamp puede recortar picos; un limitador posterior no puede reparar ese recorte |

### Hallazgos que requieren corrección antes de prometer sincronización

1. **Falta de stretching real.** El grafo `player → transition stage → mixer` conserva las velocidades originales. El badge «Tempo Sync» no prueba sincronía sostenida.
2. **Confianza sin evidencia temporal.** Si falta audio, una etiqueta BPM puede producir fase 0 y confianza 0,45. Dos pistas con BPM compatibles pueden declararse emparejadas sin haber localizado un solo golpe real.
3. **Etiquetas que dominan aunque contradigan el detector.** Al elegir `periodMs`, la rama de desacuerdo usa `hintPeriod ?? detectedPeriodMs`: si hay etiqueta, también gana ahí. Además se fuerza una confianza mínima de 0,45 cuando existe esa etiqueta. Esto no se comporta como una pista opcional que el audio pueda refutar.
4. **Periodo/fase potencialmente inconsistentes.** La fase se calcula con `bestLag`, pero el periodo devuelto puede sustituirse por el BPM de la etiqueta. No necesariamente describen la misma rejilla.
5. **Resolución limitada.** La ventana saliente tiene bins de 50 ms; la entrante de 25 ms. El periodo se estima en pasos de bins y la cuantización final de duración vuelve al formato del modelo de transición. Esto no equivale a precisión de downbeat.
6. **Caché de pareja incompleta.** La clave guarda URLs, duraciones y tres parámetros, pero devuelve un `AnalysisResult` con el spec completo. No identifica modificación del archivo, BPM ni todos los cambios de curvas/filtros. Puede devolver un plan viejo después de editar ajustes o etiquetas. La caché inferior de slices sí usa tamaño/mtime; eso no invalida un resultado ya encontrado en la caché superior.
7. **Ganancia no conservativa.** Las dos curvas actuales llegan a 0,944 en el centro. Para igual nivel y señales no correlacionadas, solo esas ganancias implican aproximadamente +2,51 dB de potencia; para señal idéntica en fase, +5,52 dB. Los filtros y la música real cambian el resultado: es una advertencia matemática, no una medición de clipping de canciones reales.
8. **Política de álbum insuficiente para imitar la experiencia de Apple.** El planner comprueba repeat-one, A–B, duraciones y configuración. La protección de una secuencia original de álbum necesita una política explícita adicional. Las reglas de Transition Studio deben conservarse como decisiones del usuario.

### Comprobación reproducible

Ejecutar desde la raíz:

```sh
python3 Tools/automix_lab/boundary_audit.py --output docs/research/automix-boundary-probes.json
```

El script lee del Swift actual los puntos de las curvas y las tolerancias; calcula deriva y ganancia con rejillas ideales. **No ejecuta el DSP de iOS ni reproduce el algoritmo privado de Apple.**

| Pareja | Compatibilidad aritmética actual | Diferencia entre beats de índice 8 sin stretching | Rate entrante necesario |
|---|---:|---:|---:|
| 120 → 120 BPM | Sí | 0 ms | 1,0000 |
| 120 → 128 BPM | Sí | 250 ms | 0,9375 |
| 120 → 136 BPM | Sí | 470,59 ms | 0,88235 |
| 128 → 92 BPM | No | 1.467,39 ms | 1,3913 |

La compatibilidad no es el problema por sí sola: se vuelve engañosa cuando no existe el procesamiento temporal que tendría que acompañarla. Las pruebas actuales con pulsos sintéticos y 120/120 BPM no validan ese procesamiento ausente.

## 4. Arquitectura propuesta para implementarlo

### Análisis de pista

Un `TrackMixAnalysisStore` versionado produciría rejillas locales, incertidumbre, regiones de energía, sonoridad y candidatos estructurales. Analizar por streaming y prioridades, con caché persistente por huella de archivo + versión del analizador; invalidar al reemplazar audio o corregir tags relevantes. Cancelar trabajo obsoleto al cambiar de cola. Los límites de memoria y batería se medirían en iPhone.

Primera aproximación: análisis multirresolución de inicio/final más largos cuando haga falta; ampliar contexto solo si la confianza lo justifica. No asumir que decodificar toda la biblioteca a PCM en memoria es aceptable. Identificar propiedades de pista por separado de decisiones de pareja y preferencias.

### Plan de pareja inmutable

Un `AdaptiveMixPlan` separado del `TransitionSpec` manual almacenaría:

- Identidades/versiones de ambas entradas y ajustes utilizados.
- Estrategia: continuidad original, corte natural, fundido, mezcla sincronizada.
- Cues en tiempo de archivo; inicio y duración en tiempo de salida.
- Rejilla y confianza utilizadas; razón explícita del fallback.
- Mapa de rate por deck, preservación de pitch y retorno a velocidad natural.
- Curvas de ganancia, filtros/graves opcionales y margen de nivel.
- Latencia prevista y presupuesto de preparación.

No reutilizar el spec completo de una pareja bajo una clave que omite parte de sus ajustes. Si el análisis llega tarde, usar un fallback ya válido: no mover un cue que está sonando.

### Render y scheduling

Probar primero `AVAudioUnitTimePitch` por deck; Apple lo documenta para variar rate y pitch independientemente [S6]. Que admita un rango amplio no significa que cualquier cambio de tempo resulte musicalmente transparente. Un límite inicial moderado —por ejemplo ±4–6 %— sería una hipótesis de producto a validar; 120→128 exige −6,25 %, por lo que ese ejemplo podría caer al fallback en una primera versión conservadora.

Grafo procesado propuesto:

`player → time stretch → ganancias/filtros de transición → mixer → EQ con headroom → protección de picos → salida`

Medir latencia por ruta y calidad del stretcher [S7]. Dos llamadas `play(at: mismoHost)` no garantizan llegada acústica simultánea si las cadenas tienen latencias diferentes. Preparar nodos y decodificadores antes, hacer pre-roll silenciado y programar entrada y automatización respecto al mismo reloj de salida. No reconstruir el grafo al tocar un botón. Ni lectura de archivos, ni análisis, ni asignaciones grandes en el callback de audio.

Como primer diseño, mantener A a velocidad natural y adaptar B. Eso reduce la alteración del tema ya audible. Después del solapamiento, devolver B suavemente a 1. Recalcular la trayectoria si se interrumpe la mezcla; no reutilizar milisegundos de archivo como si fueran milisegundos de salida.

Rubber Band es una alternativa de stretching para comparar, no un paquete ya elegido. Su licencia GPL/comercial y la de Essentia AGPL/comercial deben revisarse antes de integrarlas; las licencias de modelos pueden diferir de las del código [S11, S12]. Empezar con el AU del sistema evita incorporar dependencias grandes antes de medir necesidad.

## 5. Política audible y controles

Orden de decisión propuesto:

1. Bit-Perfect, repeat-one, A–B o ausencia de siguiente entrada: respetar la política de reproducción y no iniciar mezcla incompatible.
2. Regla explícita de Transition Studio: conservar cues y curvas del usuario, salvo bypass efectivo de DSP.
3. Álbum contiguo reproducido en su orden original: preservar continuidad por defecto; no deducirlo solo por un título de álbum coincidente.
4. Rejillas estables, tempo compatible y material seguro: candidato sincronizado.
5. Ritmo incierto, voces en conflicto, tempo variable o ajuste excesivo: fundido adaptativo breve o final/inicio natural.
6. Análisis ausente, tarde o archivo problemático: fallback seguro que no retrase Play ni cambie la cola.

Los umbrales y duraciones deben ser de amp, calibrados; no presentarlos como valores de Apple. El modo automático no debe reordenar canciones para buscar mezclas fáciles.

Settings debería mostrar **Desactivado / Fundido / Mezcla inteligente**, con duración fija solo para Fundido y duración automática/límite orientativo en Mezcla inteligente. La distribución completa de estos ajustes está desarrollada en [la auditoría de Settings](settings-audit.md). La configuración avanzada de cambios manuales debe seguir separada: pulsar Siguiente exige respuesta inmediata, sin esperar a terminar un análisis. Mostrar «Ritmo sincronizado» únicamente cuando el motor esté aplicando un plan que lo garantice dentro de su tolerancia. Distinguir modo configurado de modo efectivo, por ejemplo «Mezcla inteligente · suspendida por salida directa».

## 6. Integración sin romper el resto

| Archivo/área | Cambio necesario |
|---|---|
| `SmartBlendAutoMix.swift` | Separar estimación musical y decisión; eliminar confianza de fase inventada; caché válida |
| `TransitionAnalysis.swift` | Características espectrales/temporales apropiadas; conservar análisis de preview existente |
| `TransitionPlanner.swift` | Política de estrategia, continuidad de álbum y fallback |
| `AudioEngine.swift` | Stretch por deck, pre-roll, latencias, interrupciones y recuperación |
| `TransitionStageKernel.swift` / `TransitionAutomation.swift` | Consumir el plan de salida y automatizar sin clicks |
| `PlayerController.swift` | Preparación anticipada y cancelación; estado audible veraz |
| `PlaybackPreferences.swift` y clocks de UI/letras | Interpolar según source time real cuando rate ≠ 1 |
| `EqKernel.swift` y protección de nivel | Revisar hard clipping y presupuesto de headroom conjuntamente |
| Settings / Transition Studio | Modo global claro; reglas por colección/pareja con precedencia visible |

No es una animación de SwiftUI ni una mejora meramente visual de Transition Studio. El primer incremento de implementación debería corregir veracidad del estado, confianza/caché y fallback; el siguiente añadiría stretching con scheduling medido. La detección avanzada de frases/voces vendría con evaluación auditiva, no con etiquetas prometiendo una calidad aún no medida.

## 7. Cómo demostrar que funciona

- Señales sintéticas con posiciones conocidas: igualdad de BPM, 120/128, mitad/doble, silencio, síncopa, 3/4 y tempo variable. Verificar error acumulado al final, no solo en el primer golpe.
- Render PCM real del motor: fase de ataques, continuidad de pitch, ausencia de clicks, picos y nivel antes/durante/después; medir compensación con impulsos.
- Criterios iniciales a validar: error de alineación alto-percentil inferior a unos 20–30 ms en casos rítmicos estables y aceptados; no prometer esa cifra para rubato. Registrar tasa de fallback y de falsas mezclas sincronizadas.
- Corpus propio/autorizado de al menos unas 100 parejas heterogéneas, con anotación de cues y evaluación reservada. Incluir pop con voces desde el inicio, electrónica, hip-hop, rock en vivo, clásica, ambient, medleys y pistas cortas.
- Escuchas comparativas ciegas: crossfade actual, versión adaptativa y, donde sea posible sobre contenido equivalente y uso autorizado, experiencia de Apple. Evaluar choques de voz, doble kick, bombeo, pérdida de transitorios y recortes de frases.
- Pruebas de app: background/pantalla bloqueada, Bluetooth y DAC, pausa/reanudación dentro del solapamiento, seek, cambios rápidos de cola, shuffle, repeat, A–B, rutas de audio y modo directo.
- Rendimiento real: underruns, CPU, energía, memoria y tiempo de preparación en dispositivos antiguos compatibles. Las pruebas sintéticas por sí solas no certifican calidad de mezcla musical.

No se han realizado en esta investigación grabaciones comparativas de Apple Music ni escuchas de un nuevo stretcher en iPhone. Los resultados reproducidos son de auditoría estática y aritmética; esos ensayos de audio son criterios de aceptación de la implementación posterior.

## Fuentes consultadas

- **S1.** Apple Newsroom, 9/06/2025: [Apple elevates the iPhone experience with iOS 26](https://www.apple.com/newsroom/2025/06/apple-elevates-the-iphone-experience-with-ios-26/).
- **S2.** Apple: [Apple Music, Listening Experience](https://www.apple.com/apple-music/).
- **S3.** Apple, guía de iOS 26: [Transition songs in Music on iPhone](https://support.apple.com/guide/iphone/transition-songs-iphadf2fe1f4/26.0/ios/26.0).
- **S4.** Apple Support, 12/11/2026: [How to turn AutoMix or Crossfade on or off](https://support.apple.com/en-us/105067).
- **S5.** Apple Developer: [MusicPlayer.Transition](https://developer.apple.com/documentation/musickit/musicplayer/transition), [ApplicationMusicPlayer.transition](https://developer.apple.com/documentation/musickit/applicationmusicplayer/transition).
- **S6.** Apple Developer: [AVAudioUnitTimePitch](https://developer.apple.com/documentation/avfaudio/avaudiounittimepitch), [rate](https://developer.apple.com/documentation/avfaudio/avaudiounittimepitch/rate), [overlap](https://developer.apple.com/documentation/avfaudio/avaudiounittimepitch/overlap).
- **S7.** Apple Developer: [AVAudioNode.latency](https://developer.apple.com/documentation/avfaudio/avaudionode/latency) y [scheduleSegment](https://developer.apple.com/documentation/avfaudio/avaudioplayernode/schedulesegment(_:startingframe:framecount:at:completionhandler:)).
- **S8.** MTG/UPF: [Essentia RhythmExtractor2013](https://essentia.upf.edu/reference/std_RhythmExtractor2013.html).
- **S9.** madmom: [Downbeat features](https://madmom.readthedocs.io/en/v0.16.1/modules/features/downbeats.html), con referencia a Böck, Krebs y Widmer, ISMIR 2016.
- **S10.** EBU: [R128: Loudness normalisation and permitted maximum level of audio signal](https://tech.ebu.ch/publications/r128).
- **S11.** Breakfast Quay: [Rubber Band Library](https://breakfastquay.com/rubberband/).
- **S12.** MTG/UPF: [Licensing Essentia](https://essentia.upf.edu/licensing_information.html).
