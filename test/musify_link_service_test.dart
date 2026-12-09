import 'package:flutter_test/flutter_test.dart';
import 'package:musify/models/stream_source.dart';
import 'package:musify/services/share/musify_link_service.dart';

void main() {
  group('MusifyLinkService.parseLink', () {
    test('parses standard Spotify track, playlist, album, and artist URLs', () {
      final track = MusifyLinkService.parseLink(
        'https://open.spotify.com/track/0VjIjW4GlUZAMYd2vXMi3b?si=abc123',
      );
      expect(track?.type, MusifyLinkType.track);
      expect(track?.id, '0VjIjW4GlUZAMYd2vXMi3b');

      final intlTrack = MusifyLinkService.parseLink(
        'https://open.spotify.com/intl-fa/track/0VjIjW4GlUZAMYd2vXMi3b',
      );
      expect(intlTrack?.type, MusifyLinkType.track);
      expect(intlTrack?.id, '0VjIjW4GlUZAMYd2vXMi3b');

      final pl = MusifyLinkService.parseLink(
        'https://open.spotify.com/playlist/37i9dQZF1DXcBWIGoYBM5M',
      );
      expect(pl?.type, MusifyLinkType.playlist);
      expect(pl?.id, '37i9dQZF1DXcBWIGoYBM5M');

      final album = MusifyLinkService.parseLink(
        'https://open.spotify.com/album/4yP0hdKOZPNshxUOjY0cZj',
      );
      expect(album?.type, MusifyLinkType.album);
      expect(album?.id, '4yP0hdKOZPNshxUOjY0cZj');

      final artist = MusifyLinkService.parseLink(
        'https://open.spotify.com/artist/1Xyo4u8uXC1ZmMpatF05PJ',
      );
      expect(artist?.type, MusifyLinkType.artist);
      expect(artist?.id, '1Xyo4u8uXC1ZmMpatF05PJ');
    });

    test('parses spotify: URIs and musify:// direct play links while ignoring OAuth callback', () {
      final uriTrack = MusifyLinkService.parseLink('spotify:track:4TolouKon123');
      expect(uriTrack?.type, MusifyLinkType.track);
      expect(uriTrack?.id, '4TolouKon123');

      final direct = MusifyLinkService.parseLink(
        'musify://play?t=Tolou+Kon&a=Ebi&s=radioJavan&id=9988',
      );
      expect(direct?.type, MusifyLinkType.directTrack);
      expect(direct?.title, 'Tolou Kon');
      expect(direct?.artist, 'Ebi');
      expect(direct?.source, AudioSourceType.radioJavan);
      expect(direct?.id, '9988');

      expect(
        MusifyLinkService.parseLink('musify://callback?code=xyz&state=123'),
        isNull,
      );
    });

    test('parses GitHub Pages App Links for Spotify and direct tracks', () {
      final ghTrack = MusifyLinkService.parseLink(
        'https://mohammadmahdi1928.github.io/musify/?track=0VjIjW4GlUZAMYd2vXMi3b&t=Blinding+Lights&a=The+Weeknd',
      );
      expect(ghTrack?.type, MusifyLinkType.track);
      expect(ghTrack?.id, '0VjIjW4GlUZAMYd2vXMi3b');
      expect(ghTrack?.title, 'Blinding Lights');

      final ghPl = MusifyLinkService.parseLink(
        'https://mohammadmahdi1928.github.io/musify/?playlist=pl_999&t=Night+Mix',
      );
      expect(ghPl?.type, MusifyLinkType.playlist);
      expect(ghPl?.id, 'pl_999');

      final ghDirect = MusifyLinkService.parseLink(
        'https://mohammadmahdi1928.github.io/musify/?t=Tolou+Kon&a=Ebi&s=radioJavan&id=1234',
      );
      expect(ghDirect?.type, MusifyLinkType.directTrack);
      expect(ghDirect?.title, 'Tolou Kon');
      expect(ghDirect?.artist, 'Ebi');
      expect(ghDirect?.source, AudioSourceType.radioJavan);
    });
  });
}
