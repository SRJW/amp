# Repositorio de amp para instaladores de IPA

Añade esta URL en la sección de repositorios o fuentes del instalador:

https://raw.githubusercontent.com/SRJW/amp/without-animated-art/source.json

Utiliza el formato de fuentes de AltStore/SideStore, también empleado por repositorios de FlareStore. Incluye tanto `versions` como los campos de versión antiguos para admitir más clientes. La importación depende de que el instalador acepte este formato; no es un paquete notarizado para AltStore PAL.

La fuente identifica la app original como `com.amp`. Firmar e instalar sigue siendo responsabilidad del instalador y de tu perfil. Si cambias el identificador al firmar, el instalador debe conservar la asociación con la app de la fuente para reconocer sus actualizaciones.

## Actualizaciones y avisos

Cada publicación normal actualiza el JSON después de subir y verificar la IPA. Las publicaciones manuales en GitHub activan además el workflow **Update installer repository**. Este también puede ejecutarse manualmente para reparar la fuente sin recompilar la app.

La fuente incluye versión y build reales del binario, fecha, tamaño, checksum, descarga, icono, permisos de app y widget y notas de esa versión. Mantiene las cinco versiones recientes y entradas de novedades con `notify: true` para los clientes que admiten esos avisos.

El JSON permite detectar actualizaciones; no envía notificaciones push por sí mismo. Activa las comprobaciones de actualización y las notificaciones del instalador. iOS y cada cliente determinan la frecuencia de comprobación.

## Comprobaciones antes de publicar

El generador rechaza borradores, versiones preliminares, versiones o identificadores distintos de los de la IPA, descargas ajenas al repositorio oficial y discrepancias de tamaño o checksum. También impide sustituir una versión por otro binario o anunciar una versión anterior a la que ya ofrece la fuente.

El comando local equivalente, una vez publicada la versión, es:

```sh
gh api repos/SRJW/amp/releases/tags/v1.1.BUILD > published-release.json
python3 Tools/install_source.py --ipa amp.ipa --release published-release.json --publish
```

Referencia del formato: https://faq.altstore.io/developers/make-a-source
