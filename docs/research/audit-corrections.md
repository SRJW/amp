# Correcciones de la auditoría · primera implementación

29 de noviembre de 2026. Rama `fix/audit-reliability-settings`.

Esta implementación excluye el desarrollo de AutoMix. No sustituye el motor de audio ni cambia
los centros, tamaños o materiales de la navegación. El historial de la auditoría original se
conserva; sus probes describen la revisión auditada, no son tests de la implementación nueva.

## Datos y reproducción

| Hallazgo | Cambio implementado | Comprobación |
|---|---|---|
| A01 | Una base que no abre conduce a una pantalla de recuperación con reintento. La base original no se sustituye; la biblioteca temporal de dependencias no es navegable y los intents/atajos no pueden usarla. Se cierran conexiones SQLite fallidas. | Test con un archivo SQLite inválido; validación de la pantalla en iPhone pendiente. |
| A02 | Errores JSON agrupados y visibles; reintento de la última escritura; copia de recuperación antes de sustituir un archivo ilegible; escrituras atómicas conservadas. | Tests de JSON inválido y recuperación tras fallo de escritura. |
| A03 | Enumeración con errores propagados, propiedades obligatorias y segunda comprobación del inventario. Un escaneo incompleto no alcanza la reconciliación de bajas. | Tests con carpeta ausente y carpeta realmente vacía. |
| A04 | Huella SHA-256 completa por archivo y conservación del ID en movimientos inequívocos; IDs nuevos no colisionan con canciones movidas; la cola recibe las rutas/metadatos actualizados sin reiniciar el audio. Migración aditiva de esquema 2 → 3. | Tests de traslado, favoritos, playlist, historial, marcadores, duplicados ambiguos y reutilización de la ruta original. |
| A05 | Temporizador ligado a la entrada; evita mezcla y gapless anticipados, retira sucesoras ya preparadas y restablece la pista elegida si se arma durante una mezcla. | Test de fin de pista con cola/repetición y callback obsoleto; solapamiento audible en iPhone pendiente. |
| A06 | La recuperación conserva la intención de pausa y comunica el archivo fallido. Se conserva el límite de un recorrido por la cola. | Test de seek pausado con archivo ausente y sucesora válida usando AVAudioEngine. |

### Límites deliberados de la identidad

La primera lectura después de actualizar establece las huellas existentes. No puede reconstruir
con certeza movimientos ocurridos antes de establecer esa referencia. Un movimiento con edición
simultánea de bytes, o varias copias idénticas que se mueven juntas, no se reasocia por conjetura.
No se empareja por título o duración. Los IDs emitidos quedan reservados para impedir que un archivo nuevo herede referencias antiguas; las referencias huérfanas anteriores a esta migración también se comprueban. El borrado explícito elimina el digest del archivo y conserva solo la reserva anónima del ID. Las referencias antiguas se conservan para no atribuir
favoritos o historial a una copia arbitraria.

Los archivos nuevos reciben un ID independiente de su nombre/ruta; todos los IDs ya guardados se conservan.

Las huellas se leen por bloques; las siguientes lecturas reutilizan las de archivos con la misma
ruta, tamaño y fecha. La primera indexación realiza trabajo adicional de disco. Este coste debe
medirse con bibliotecas grandes en dispositivo; no se afirma una mejora de batería o velocidad.

## Coherencia y feedback

- **A07:** puente de tipografía del sistema a tablas/grillas UIKit: diseño, negrita, localización
  y tamaños accesibles. Alturas calculadas con UIFontMetrics; los centros de navegación no cambian.
  Encabezados hospedados reciben paleta, idioma y preferencias tipográficas explícitas.
- **A08:** el índice alfabético no aparece en órdenes por fecha, año o reproducciones. El numeral
  sigue al inicio. La navegación en orden inverso y otros alfabetos requiere revisión de uso.
- **A09:** el scanner invalida las carátulas de archivos modificados y las rutas trasladadas tras
  confirmar la transacción. Los avisos a UI se entregan en el hilo principal. Aprovecha el broker existente para paletas, miniaturas y widget.
- **A10:** mensajes vacíos y estados de selección accesibles usan localización. Se añaden textos
  españoles para las opciones, avisos y mensajes nuevos; otros idiomas usan el fallback existente.
- **A11:** el intent comunica timeout, biblioteca inaccesible o cola vacía como error, conservando
  `openAppWhenRun = false`. Esto no cambia los permisos de firma ni promete solucionar todos los
  fallos de WidgetKit.
- **A12:** progreso de importación, errores del selector y de marcadores; copias intermedias bajo
  nombre oculto y publicación del archivo completo. La importación no incorpora cancelación de
  copias ya en curso ni una nueva pantalla de historial de resultados.
- **A13:** Wi-Fi distingue navegar dentro de amp de pasar al fondo. No se introduce timeout ni se
  interrumpen transferencias largas por cambiar de página.
- **A14:** documentación de widgets, nombres de IPA, comandos y navegación fija actualizada.

El interruptor visual personalizado permite activar toda su superficie, incluida la etiqueta.
La representación accesible conserva su Toggle enlazado al mismo estado. El test del teclado
ya no depende de que exista una tecla inglesa «a».

## Settings

Nueve entradas principales, conservando las rutas antiguas y todas las claves de preferencias:

- Música: **Reproducción y transiciones**, **Sonido y salida**, **Biblioteca y archivos**.
- Tu amp: **Now Playing**, **Apariencia y accesibilidad**, **Widgets y controles del sistema**, **Idioma**.
- Soporte: **Actualizaciones**, **Ayuda, privacidad e información**.

El ecualizador se encuentra junto a salida/auriculares. Las herramientas de etiquetas/carátulas
se encuentran en Biblioteca y archivos. Now Playing reúne fondo, cinco botones, waveform y acceso
al visualizador. Widgets tiene presencia propia e instrucciones para elegir las tres variantes
por instancia en la galería de iOS; no introduce un selector global que cambie widgets existentes.

La búsqueda de ajustes encuentra destinos y sinónimos (SF Pro, negrita, DAC, carátula, wifi, widget)
sin buscar ni enviar archivos musicales. Biblioteca enlaza la personalización existente, Files y
Wi-Fi. Diseño de fuente y negrita están en Texto; los temas importados se gestionan en un grupo
desplegable y se pueden borrar sin aplicarlos. Las filas no fuerzan 88 puntos de altura: se adaptan
al contenido con un mínimo accesible de 44. El movimiento del visualizador se identifica con su
alcance. Los detalles de proveedores/datos de búsqueda están bajo Privacidad, después de la tarea.
La raíz muestra tema/fuente activos, número de canciones y versión instalada.

El interruptor de transiciones es realmente global. Otro control permite desactivar solo el
valor predeterminado manteniendo reglas locales. El estado bit-perfect explica que se omiten
las transiciones sin perder sus valores. Restablecer los ajustes globales requiere confirmación
con alcance explícito. Restablecer el fondo ya no borra los cinco botones personalizados;
los botones tienen una acción separada. La vista previa del reproductor conserva navegación
sin cápsula y no ofrece el antiguo control de cápsula que no afectaba a la vista real.

Actualizaciones sigue usando la comprobación de versiones existente. No se añade un servicio
push, ni se promete aviso inmediato de nuevas versiones.

## Regresión encontrada al validar la vuelta al minirreproductor

En iOS 26, después de cerrar el reproductor, el área accesible de Play/Pause podía ocupar toda
la cápsula del minirreproductor y tapar el botón del título. El cristal interactivo estaba aplicado
al contenedor compuesto. Ese contenedor mantiene ahora el mismo material como fondo decorativo;
cada botón conserva su región de entrada y el feedback propio. Play/Pause aplica el efecto nativo
directamente a su etiqueta acotada, y el botón tiene su propio frame y elemento accesible; el efecto
no vive en una forma interactiva dentro del fondo. La etiqueta decorativa queda fuera del árbol
accesible; el nombre y el identificador pertenecen al botón real. Los controles sueltos mantienen
el cristal interactivo. No se cambian dimensiones, centros ni navegación. Las pruebas abren,
cierran y vuelven a abrir el reproductor con y sin Reducir movimiento, y comprueban que las zonas
accesibles de título y Play/Pause no se solapan.

## Validación y pendientes

Validación completada, con revisiones identificadas:

- **Herramientas:** 10 pruebas Python aprobadas.
- **Unitarias:** 716 aprobadas, 1 omitida, 0 fallos (717 casos), revisión `17f59b3`.
  [Ejecución de unidades](https://github.com/SRJW/amp/actions/runs/46318501856).
  Incluye los 14 nuevos casos de fiabilidad. Se excluye el análisis de tempo sin cambios,
  dentro del trabajo de AutoMix aplazado; el benchmark de VYBE retirado no pertenece al target.
- **Interfaz:** 6 aprobadas, 0 fallos, revisión `97a63f1`.
  [Ejecución de interfaz](https://github.com/SRJW/amp/actions/runs/46321003737).
  Comprueba búsqueda de widgets desde Settings, contraste sin carátula, teclado, coordenadas
  compartidas de navegación y ciclos de cierre/reapertura con y sin Reducir movimiento.
  Las únicas modificaciones de aplicación entre ambas revisiones son la presentación del
  botón del minirreproductor y su superficie de cristal, comprobadas en esta ronda de interfaz.
- **IPA única 1.1.256:** app y widget compilados, parche de FlareStore aplicado y verificado,
  archivo ZIP íntegro, versiones/identificadores consistentes y SHA-256 coincidente con la
  verificación del parche. Los permisos declarados se conservan; siguen requiriendo una firma
  válida para el dispositivo. [Compilación](https://github.com/SRJW/amp/actions/runs/46321007011).
  Las comprobaciones nativas de empaquetado también cubren borrado, waveform, almacenamiento
  del widget, cambios rápidos de portada, historial, compartir audio y detección de versiones.

Linux no compila SwiftUI ni sustituye un iPhone con el perfil de firma real.

Pendientes de dispositivo: material Liquid Glass, teclado/rotación, contraste de encabezados,
Dynamic Type, restauración del widget con firma real, temporizador durante solapamiento audible,
importación grande y coste inicial de huellas. No se han hecho ajustes especulativos de geometría
ni se ha añadido un motor nuevo de mezcla.
