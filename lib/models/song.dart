/// 歌曲 / 歌单 / 歌词行模型，对齐安卓 `model/Song.kt`、`SongJson.kt`。
class Song {
  final int id;
  final String name;
  final String artist;
  final String album;
  final String picURL;
  final int durationMs;
  final String? kugouHash;
  final String? kugouFlacHash;

  /// 酷狗 audio_info 里的 `hash_high`，即 24bit Hi-Res 那一路的 hash。
  /// 只有榜单类接口（`audio_info`）会给，日推 / 搜索 / 歌单一般没有，为空不代表该曲没有 Hi-Res。
  final String? kugouHiresHash;
  final String? albumId;
  final int albumAudioId;
  final int mixSongId;
  final int fileId;

  /// 网易云歌曲 id（sourceName == 'netease' 时有效）。
  final int neteaseId;
  final String sourceName;

  const Song({
    required this.id,
    required this.name,
    required this.artist,
    required this.album,
    required this.picURL,
    required this.durationMs,
    this.kugouHash,
    this.kugouFlacHash,
    this.kugouHiresHash,
    this.albumId,
    this.albumAudioId = 0,
    this.mixSongId = 0,
    this.fileId = 0,
    this.neteaseId = 0,
    this.sourceName = 'kugou',
  });

  bool get isNetease => sourceName == 'netease' || neteaseId > 0;

  String get durationText {
    if (durationMs <= 0) return '--:--';
    final total = durationMs ~/ 1000;
    final m = total ~/ 60;
    final s = total % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'artist': artist,
        'album': album,
        'picURL': picURL,
        'durationMs': durationMs,
        'kugouHash': kugouHash,
        'kugouFlacHash': kugouFlacHash,
        'kugouHiresHash': kugouHiresHash,
        'albumId': albumId,
        'albumAudioId': albumAudioId,
        'mixSongId': mixSongId,
        'fileId': fileId,
        'neteaseId': neteaseId,
        'sourceName': sourceName,
      };

  factory Song.fromJson(Map<String, dynamic> j) => Song(
        id: _asInt(j['id']),
        name: (j['name'] as String?) ?? '未知歌曲',
        artist: (j['artist'] as String?) ?? '未知歌手',
        album: (j['album'] as String?) ?? '',
        picURL: (j['picURL'] as String?) ?? '',
        durationMs: _asInt(j['durationMs']),
        kugouHash: _isNull(j['kugouHash']) ? null : j['kugouHash'] as String?,
        kugouFlacHash:
            _isNull(j['kugouFlacHash']) ? null : j['kugouFlacHash'] as String?,
        kugouHiresHash:
            _isNull(j['kugouHiresHash']) ? null : j['kugouHiresHash'] as String?,
        albumId: _isNull(j['albumId']) ? null : j['albumId'] as String?,
        albumAudioId: _asInt(j['albumAudioId']),
        mixSongId: _asInt(j['mixSongId']),
        fileId: _asInt(j['fileId']),
        neteaseId: _asInt(j['neteaseId']),
        sourceName: (j['sourceName'] as String?) ?? 'kugou',
      );

  static bool _isNull(Object? v) => v == null;

  static int _asInt(Object? v) {
    if (v == null) return 0;
    if (v is int) return v;
    if (v is double) return v.toInt();
    return int.tryParse(v.toString()) ?? 0;
  }
}

class Playlist {
  final int id;
  final String gid;
  final String name;
  final String cover;
  final int count;

  /// 歌单来源：kugou / netease（决定详情页用哪个接口取曲目）。
  final String sourceName;

  const Playlist({
    required this.id,
    required this.gid,
    required this.name,
    required this.cover,
    required this.count,
    this.sourceName = 'kugou',
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'gid': gid,
        'name': name,
        'cover': cover,
        'count': count,
        'sourceName': sourceName,
      };

  factory Playlist.fromJson(Map<String, dynamic> j) => Playlist(
        id: Song._asInt(j['id']),
        gid: (j['gid'] as String?) ?? '',
        name: (j['name'] as String?) ?? '',
        cover: (j['cover'] as String?) ?? '',
        count: Song._asInt(j['count']),
        sourceName: (j['sourceName'] as String?) ?? 'kugou',
      );
}

class LyricLine {
  final double time;
  final String text;

  const LyricLine({required this.time, required this.text});

  Map<String, dynamic> toJson() => {'time': time, 'text': text};

  factory LyricLine.fromJson(Map<String, dynamic> j) => LyricLine(
        time: (j['time'] as num?)?.toDouble() ?? 0.0,
        text: (j['text'] as String?) ?? '',
      );
}
