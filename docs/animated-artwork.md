# Animated Apple Music artwork

amp can optionally look up Apple Music animated cover streams using the public API provided by [m8tec/apple-music-animated-artworks](https://github.com/m8tec/apple-music-animated-artworks).

## Enable it

Open **Settings → Now Playing → Animated artwork** and enable **Animated Apple Music artwork**. It is off by default. When disabled, amp does not query the artwork service or stream animated covers.

The lookup uses the current song's artist, album, and title against `https://artwork.m8tec.top/api/v1/artwork/search`. Successful and negative results are cached on the device for 30 days. If the service has no match or is unavailable, amp keeps using the embedded cover art.

## Player and Lock Screen

The full-screen player renders the square or tall HLS artwork stream silently, looping it while music is playing and pausing it with playback. Reduce Motion keeps the static cover in the app.

On iOS 26 and later, amp also supplies Apple's `MPMediaItemAnimatedArtwork` objects to Now Playing when the platform reports support for the square and/or tall format. Apple requires a local video file for system artwork, so amp exports a short MP4 from the HLS stream only when the system requests it, then caches that file. The ordinary static cover remains available as a preview/fallback. On iOS 17–25 and unsupported system surfaces, the Lock Screen continues to show static artwork.

The operating system may choose the preview instead of animation in Low Power Mode, Low Data Mode, elevated thermal conditions, or when the listener disables animated images or enables Reduce Motion.

## Network and privacy

When the setting is enabled, artist, album, and title metadata are sent to the m8tec artwork API to resolve matching Apple Music animated artwork. The API may in turn contact Apple Music. No amp account or Apple Music login is sent. Stream URLs and lookup results are cached locally. Animated streams are loaded only for the currently playing track.

The API is subject to the public instance's availability and rate limits. If it is unavailable, playback and ordinary album art are unaffected.

## Attribution

Animated artwork discovery is provided by [m8tec/apple-music-animated-artworks](https://github.com/m8tec/apple-music-animated-artworks), whose project describes its API and cache behavior in its README. amp consumes the public API; it does not copy or embed that project's server implementation.
