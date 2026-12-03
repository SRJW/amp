<h1><img src="Amp/Assets.xcassets/AppIcon.appiconset/AppIcon.png" alt="amp" width="64"> amp</h1>

Tu música, en tu iPhone. **amp** es un reproductor de audio local para iOS 17 o posterior con interfaz nativa Liquid Glass, reproducción **Bit-Perfect**, visualizadores de estudio, letras sincronizadas, editor de etiquetas/carátulas y transferencia por Wi-Fi.

[Descargar amp · Releases](https://github.com/SRJW/amp/releases) · [Fuente FlareStore / AltStore](https://raw.githubusercontent.com/SRJW/amp/without-animated-art/source.json) · [Compilaciones](https://github.com/SRJW/amp/actions/workflows/ios.yml) · [Reportar un problema](https://github.com/SRJW/amp/issues)

## Descargar e instalar

1. Abre **[Releases](https://github.com/SRJW/amp/releases)** y elige la publicación **Latest** más reciente de amp (o instala y actualiza directamente desde el repositorio de FlareStore al final de esta página).
2. En **Assets**, descarga la IPA **`amp-v<versión>.ipa`** directamente. No necesitas abrir la página de artefactos de GitHub Actions.
3. Firma e instala la IPA con [FlareStore](https://github.com/SRJW/amp/raw/without-animated-art/source.json), [SideStore](https://sidestore.io/) o [AltStore Classic](https://altstore.io/), usando tu cuenta de Apple.
4. Añade música con **+**, desde **Archivos → En mi iPhone → amp**, o mediante la transferencia por Wi-Fi.

Las IPAs publicadas son compilaciones de desarrollo **sin firma**; no se instalan directamente desde Safari. Con una cuenta gratuita de Apple normalmente debes renovar la firma cada siete días. Para conservar tu biblioteca al actualizar, instala la nueva versión sobre la anterior con la misma identidad de firma e identificador de aplicación.

Esta rama, **`without-animated-art`**, publica las entregas estables (`Latest`) sincronizadas entre GitHub Releases, el avisador interno de la app y `source.json` para FlareStore.

## Funciones

- **Biblioteca estilo Apple Music**: canciones, álbumes, artistas, álbumes de artistas, favoritos y playlists, con pestañas reordenables, barra alfabética lateral (`A–Z` y `#`), filtros persistentes y búsqueda instantánea.
- **Reproductor Liquid Glass**: portada de borde a borde, mezcla de colores entre canciones, cambios de pista deslizando la portada, tarjeta flotante de opciones (`⋯`), waveform interactivo y tamaños de controles ajustables.
- **Audio fiel y Modo Bit-Perfect**: decodificación nativa sin alteraciones (`32-bit float` / Core Audio + Xiph Ogg/Opus), cambio automático de frecuencia de muestreo para DACs USB-C/Lightning y panel **Audio Details** en tiempo real.
- **Suite de visualizadores de estudio**: **Spectrum** (curva FFT logarítmica + barras estéreo L/R y LUFS), **Vectorscope** (goniómetro L/R + correlación estéreo), **VU Meter** analógico, **Waveform** y **Particles** reactivo al ritmo.
- **Cola y reproducción**: reproducción continua (*gapless*), aleatoria, repetición, marcadores, bucles A–B y **Transition Studio** para configurar transiciones personalizadas.
- **Letras y ecualizador**: letras sincronizadas, archivos LRC, búsqueda de letras en línea y ecualizador paramétrico de 8 bandas.
- **Editor de metadatos y carátulas**: edición e incrustación atómica en MP3 (ID3v2.4), M4A/MP4, FLAC y WAV, con búsqueda de carátulas en hasta `3000×3000` JPG desde Apple Music, MusicBrainz, Deezer y Wikimedia, o importación desde Fotos/Archivos comparando resolución y peso.
- **Wi-Fi Transfer**: interfaz web autocontenida y sin conexión con el diseño de amp para enviar canciones o carpetas desde el navegador del ordenador.
- **Personalización y widgets**: temas claro/oscuro, estilos de difuminado de fondo, minirreproductor de cristal y widget **amp Player** para la pantalla de inicio.
- **Actualizaciones sincronizadas**: comprobación automática dentro de la app alineada con GitHub Releases (`Latest`) y repositorio compatible con **FlareStore / AltStore / SideStore** (`source.json`).

MP3, AAC, ALAC, FLAC, WAV, AIFF, CAF y Ogg Vorbis/Opus, con contenedores compatibles como M4A, M4B y MP4. No reproduce archivos protegidos mediante DRM.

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
