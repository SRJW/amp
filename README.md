<h1><img src="Amp/Assets.xcassets/AppIcon.appiconset/AppIcon.png" alt="amp" width="64"> amp</h1>

Tu música, en tu iPhone. **amp** es un reproductor de audio local para iOS 17 o posterior con interfaz nativa Liquid Glass, reproducción **Bit-Perfect**, visualizadores de estudio, letras sincronizadas, editor de etiquetas/carátulas y transferencia por Wi-Fi.

[Descargar amp · Releases](https://github.com/SRJW/amp/releases) · [Fuente FlareStore / AltStore](https://raw.githubusercontent.com/SRJW/amp/without-animated-art/source.json) · [Compilaciones](https://github.com/SRJW/amp/actions/workflows/ios.yml) · [Reportar un problema](https://github.com/SRJW/amp/issues)

## Capturas de pantalla

<table align="center">
  <tr>
    <td align="center"><img src="docs/screenshots/app/now-playing.png" alt="Reproductor Now Playing" width="200"><br><sub><b>Reproductor Now Playing</b></sub></td>
    <td align="center"><img src="docs/screenshots/app/player-menu.png" alt="Menú Liquid Glass" width="200"><br><sub><b>Menú flotante Liquid Glass</b></sub></td>
    <td align="center"><img src="docs/screenshots/app/lyrics.png" alt="Letras sincronizadas" width="200"><br><sub><b>Letras en pantalla completa</b></sub></td>
    <td align="center"><img src="docs/screenshots/app/equalizer.png" alt="Ecualizador paramétrico" width="200"><br><sub><b>Ecualizador de 8 bandas</b></sub></td>
  </tr>
  <tr>
    <td align="center"><img src="docs/screenshots/app/library.png" alt="Biblioteca" width="200"><br><sub><b>Biblioteca personalizable</b></sub></td>
    <td align="center"><img src="docs/screenshots/app/songs.png" alt="Canciones en modo oscuro" width="200"><br><sub><b>Canciones + barra A–Z</b></sub></td>
    <td align="center"><img src="docs/screenshots/app/songs-light.png" alt="Canciones en modo claro" width="200"><br><sub><b>Modo claro y menú contextual</b></sub></td>
    <td align="center"><img src="docs/screenshots/app/album.png" alt="Vista de Álbum" width="200"><br><sub><b>Álbumes y detalles</b></sub></td>
  </tr>
  <tr>
    <td align="center"><img src="docs/screenshots/app/multi-tag.png" alt="Editor Multi-Tag" width="200"><br><sub><b>Editor Multi-Tag (General)</b></sub></td>
    <td align="center"><img src="docs/screenshots/app/artwork-search.png" alt="Buscador de carátulas" width="200"><br><sub><b>Carátulas HD en línea</b></sub></td>
    <td align="center"><img src="docs/screenshots/app/spectrogram.png" alt="Espectrograma en vivo" width="200"><br><sub><b>Espectrograma e Info/Tags</b></sub></td>
    <td align="center"><img src="docs/screenshots/app/spotlight.png" alt="iOS Spotlight" width="200"><br><sub><b>Búsqueda en iOS Spotlight</b></sub></td>
  </tr>
</table>

## Descargar e instalar

1. Abre **[Releases](https://github.com/SRJW/amp/releases)** y elige la publicación **Latest** más reciente de amp (o instala y actualiza directamente desde el repositorio de FlareStore al final de esta página).
2. En **Assets**, descarga la IPA **`amp-v<versión>.ipa`** directamente. No necesitas abrir la página de artefactos de GitHub Actions.
3. Firma e instala la IPA con [FlareStore](https://github.com/SRJW/amp/raw/without-animated-art/source.json), [SideStore](https://sidestore.io/) o [AltStore Classic](https://altstore.io/), usando tu cuenta de Apple.
4. Añade música con **+**, desde **Archivos → En mi iPhone → amp**, mediante **Wi-Fi Transfer** o abriendo archivos de audio externos directamente en **amp**.

Las IPAs publicadas son compilaciones de desarrollo **sin firma**; no se instalan directamente desde Safari. Con una cuenta gratuita de Apple normalmente debes renovar la firma cada siete días. Para conservar tu biblioteca al actualizar, instala la nueva versión sobre la anterior con la misma identidad de firma e identificador de aplicación.

Esta rama, **`without-animated-art`**, publica las entregas estables (`Latest`) sincronizadas entre GitHub Releases, el avisador interno de la app y `source.json` para FlareStore.

## Funciones destacadas

- **Biblioteca completa estilo Apple Music & Poweramp**: *Canciones, Álbumes, Artistas, Artistas del álbum, Favoritos, Playlists, Carpetas, Jerarquía de carpetas, Géneros, Años, Compositores, Streams de internet (URL y M3U/PLS), Cola, Marcadores, Más reproducidas, Mejor/Peor valoradas, Escuchadas/Añadidas recientemente, Largas* y *Radio*.
- **Personalización nativa de biblioteca (*Customize Library*)**: lista reordenable estilo Apple Music con círculos de selección a la izquierda, iconos nativos de iOS y arrastre para mostrar, ocultar y ordenar tus secciones.
- **Navegación rápida e iOS Spotlight**: índice alfabético lateral estático (`A–Z` y `#`), valoración con **1–5 estrellas** en cada canción, buscador con selección automática del texto al tocar y canciones/álbumes indexados en **Spotlight de iOS** para reproducir al instante.
- **Reproductor Liquid Glass y transiciones nativas**: expansión fluida desde el MiniPlayer flotante a *Now Playing* (y gestos táctiles para abrir/cerrar), **waveform interactivo**, tarjeta flotante de opciones (`⋯`) y cambio de pista sin parpadeos en la portada dentro del mismo álbum.
- **Fondos dinámicos a elegir en Ajustes**: **Frosted artwork** (malla `6×6` superior e inferior continua), **Legacy mesh** (4 tonos derivados de la portada), **Adaptive** y **Solid color**.
- **Audio fiel, Bit-Perfect y análisis espectral**: motor `32-bit float` / Core Audio + Ogg Vorbis/Opus, cambio automático de frecuencia de muestreo para DACs USB-C/Lightning y panel **Info & Tags** con **espectrograma** (*Log / Linear Spek*, *All / L / R*) y métricas técnicas en tiempo real.
- **Visualizadores de estudio y Ecualizador**: **Spectrum**, **Vectorscope** (goniómetro L/R con persistencia tipo fósforo), **VU Meter** analógico, **Waveform** y **Particles**, junto a un ecualizador paramétrico de 8 bandas.
- **Letras sincronizadas con traducción**: pantalla completa con difuminado suave de portada, lectura desde archivos LRC o etiquetas incrustadas, búsqueda en línea, traducción integrada y controles rápidos en la esquina inferior derecha.
- **Editor completo de etiquetas (1 canción) y Multi-Tag (en lote)**:
  - Al seleccionar **1 canción**, abre el editor completo de **5 pestañas** estilo AudioShell (*General, Lyrics, Additional, More Additional, Sorting*) con herramientas de limpieza de letras, exportación LRC/TXT, créditos, ISRC y ordenación.
  - Al seleccionar **2 o más canciones** (en *Álbumes, Canciones, Listas inteligentes, Buscador, Carpetas, Géneros, Años, Compositores, Playlists, Artistas* o *Cola*), abre el editor **Multi-Tag (General)** con casillas independientes por campo (incluyendo *Album Artist*, *Track/Disc #*, *Rating*, *Mood*, *BPM*, recopilatorio mixto y portada), *Check All*, *Uncheck All* y *Clear All*.
  - Escritura atómica en **MP3 (ID3v2.4), M4A/MP4, FLAC, WAV y AIFF/AIF/AIFC**, más buscador de carátulas HD hasta `3000×3000` en Apple Music, MusicBrainz, Deezer y Wikimedia Commons.
- **Sound Capsule, Transition Studio y Wi-Fi Transfer**: estadísticas de escucha, editor de transiciones entre pistas, cola y bucles A–B, más servidor web local con la estética de amp para subir canciones o carpetas desde el navegador del ordenador.
- **Widgets, temas y actualizaciones sincronizadas**: tema claro/oscuro/adaptativo a la carátula, widget **amp Player** interactivo en pantalla de inicio y avisador interno de versiones conectado a GitHub Releases y `source.json` para **FlareStore / AltStore / SideStore**.

**Formatos compatibles:** MP3, AAC, ALAC, FLAC, WAV, AIFF/AIF/AIFC, CAF y Ogg Vorbis/Opus (contenedores M4A, M4B y MP4). No reproduce archivos protegidos mediante DRM.

## Eliminar canciones del teléfono

En el menú **…** de una canción o mediante una pulsación prolongada, elige **Delete from device** y confirma.

Esto borra permanentemente el archivo de la carpeta de amp visible en **Archivos**, elimina la canción de la biblioteca y las playlists y retira sus apariciones en la cola. **No se puede deshacer.** Si la canción tiene otra copia en una carpeta distinta, esa copia permanece. Quitar una canción de una playlist sigue siendo una acción independiente y conserva el archivo.

amp solo elimina archivos propios de su carpeta de música. Si iOS impide borrar un archivo, muestra el error y conserva su entrada en la biblioteca.

## Widget y controles de iOS

Añade **amp Player** desde la galería de widgets de iOS. El widget muestra la canción actual. Sus botones anterior, play/pausa y siguiente usan un intent de reproducción sin abrir la interfaz; tocar el contenido permite abrir el reproductor. Los estilos se eligen en la galería de widgets de iOS; en amp, Settings → Widgets & system controls explica las opciones y muestra el diagnóstico.

La instalación debe conservar la extensión y un App Group compartido correctamente provisionado. La aparición del widget y su acceso a los datos dependen de la firma utilizada. Más detalles: [reproductor y widget](docs/PLAYER_AND_WIDGET.md).

El reproductor comparte el archivo de audio desde el botón de compartir. La línea técnica muestra la frecuencia, bitrate y formato del archivo.

## Compilar y validar

El proyecto usa Swift, SwiftUI, AVFoundation y Core Audio. Se necesita un Mac con Xcode y [XcodeGen](https://github.com/yonaskolb/XcodeGen) para compilar iOS:

```sh
xcodegen generate
open Amp.xcodeproj
```

El proyecto usa el módulo `Amp`, el bundle ID `com.amp` y la extensión `com.amp.playerwidget`. Los datos del contenedor anterior se conservan al migrar las carpetas internas; cambiar la identidad instalada puede crear otro contenedor en iOS.

- **[iOS](.github/workflows/ios.yml)** comprueba el borrado real de archivos con casos de aislamiento, compila Release, verifica que la IPA incluya la extensión y publica `amp.ipa` en Releases. Reutiliza dependencias y productos compilados cuando la caché lo permite.
- **[iOS full validation](.github/workflows/ios-tests.yml)** ejecuta las pruebas completas unitarias, de regresión y de interacción en un simulador. Se inicia manualmente desde Actions; su resultado es independiente de la exportación de desarrollo.

Una exportación correcta no implica que se haya ejecutado la suite completa de simulador. Las notas de cada publicación indican las comprobaciones realizadas.

## Problemas y sugerencias

Abre un [issue](https://github.com/SRJW/amp/issues) con el modelo de iPhone, versión de iOS, etiqueta de la publicación de amp y pasos para reproducir el problema. Para problemas de instalación, indica también la herramienta de firma.

## Créditos y licencia

amp continúa el proyecto de [Erhu para iOS de Mohammed Azeemulla Khan / Azeem](https://github.com/MeezaUni/Erhu-iOS), con antecedentes en [erhu para Android](https://github.com/lochanpthakke/erhu) de Lochan Thakke y Kshitij Kekunnaya.

El cambio de nombre no modifica las condiciones ni los avisos de los autores originales. Consulta [LICENSE](LICENSE), [licencias y permisos](docs/LICENSING-PERMISSIONS.md) y las licencias de componentes en [ThirdParty](ThirdParty/). Las versiones históricas cubiertas por GPL conservan sus condiciones correspondientes en [LICENSES](LICENSES/).

### Installer repository

Add this source URL to FlareStore or an installer that supports AltStore-compatible sources:

https://raw.githubusercontent.com/SRJW/amp/without-animated-art/source.json

The source tracks verified public releases and is updated automatically. Enable update checks and notifications in your installer. [Source format and update behavior](docs/INSTALLER_SOURCE.md).
