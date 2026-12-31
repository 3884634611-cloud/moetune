import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';

import '../models/app_source.dart';
import '../models/audio_quality.dart';
import '../models/song.dart';
import '../net/kugou_api.dart';
import '../net/kugou_favorites.dart';
import '../net/netease_api.dart';
import '../net/netease_auth.dart';
import 'playlist_store.dart';
import '../net/flac_probe.dart';
import '../net/kugou_signed.dart';
import '../net/prefs.dart';
import 'audio_handler.dart';
import 'download_store.dart';
import 'play_mode.dart';

/// 播放器状态与队列编排，对齐安卓 `player/PlayerManager.kt`。
///
/// 播放内核用 just_audio，媒体会话由 [MoeTuneAudioHandler] 托管给系统锁屏 / 通知栏。
class PlayerStore extends ChangeNotifier {
  final MoeTuneAudioHandler handler;
  late final AudioPlayer player = handler.player;

  final List<Song> _queue = [];
  int _index = -1;
  int _playToken = 0;
  Timer? _tick;
  double? _seekTarget;
  int _seekAtMs = 0;

  static const String _kQuality = 'player.quality';

  /// 默认就是最高档 Hi-Res；只有用户手动切过才沿用上次选择，不再每次启动重置。
  static AudioQuality _initialQuality() {
    final raw = Prefs.getInt(_kQuality);
    return raw == 0 ? AudioQuality.hires : AudioQuality.fromRaw(raw);
  }

  Song? current;
  bool isPlaying = false;
  double progress = 0.0;
  double duration = 0.0;
  String? errorText;
  List<LyricLine> lyric = [];
  int activeLyricIndex = -1;
  String currentLyricText = '';
  AudioQuality quality = _initialQuality();
  String nowPlayingText = '';
  /// 每首曲子「实测播到哪一档」的记录（曲目 hash → 标签）。
  /// 切歌后这一行仍显示它当时真正的档位；否则会退回请求档位（Hi-Res），
  /// 用户看到同一首从「无损 16bit」变回「Hi-Res」，像是掉音质。
  final Map<String, String> _labelCache = {};
  bool _labelsLoaded = false;
  static const String _kLabels = 'play.label';
  static String _songKey(Song s) => s.isNetease
      ? 'netease:${s.neteaseId > 0 ? s.neteaseId : s.id}'
      : ((s.kugouHash != null && s.kugouHash!.isNotEmpty)
          ? s.kugouHash!
          : '${s.name}|${s.artist}');

  /// 上次启动记下的标签（按曲目 hash）。读失败就算了，标签只是展示用。
  void _ensureLabels() {
    if (_labelsLoaded) return;
    _labelsLoaded = true;
    try {
      final raw = Prefs.getString(_kLabels);
      if (raw.isEmpty) return;
      final m = jsonDecode(raw);
      if (m is Map) {
        m.forEach((k, v) {
          if (k is String && v is String && v.isNotEmpty) _labelCache[k] = v;
        });
      }
    } catch (_) {}
  }

  /// 列表行用：没有实测记录就返回空，让这一行不挂档位标签（不知道就别写死 Hi-Res）。
  String labelFor(Song s) {
    _ensureLabels();
    return _labelCache[_songKey(s)] ?? '';
  }

  void _setNowPlaying(String text) {
    nowPlayingText = text;
    final s = current;
    if (s == null || text.isEmpty) return;
    _ensureLabels();
    _labelCache[_songKey(s)] = text;
    // 只留最近 300 条，避免 prefs 越写越大。
    if (_labelCache.length > 300) {
      final keys = _labelCache.keys.take(_labelCache.length - 300).toList();
      for (final k in keys) {
        _labelCache.remove(k);
      }
    }
    try {
      Prefs.putString(_kLabels, jsonEncode(_labelCache));
    } catch (_) {}
  }
  String lastResolveLog = '（还没有播放过）';
  /// 本次实际播放的地址与 FLAC 头信息，供播放页诊断展示。
  String lastPlayedUrl = '';
  String lastFlacInfo = '';
  /// 本次取址是否来自网易云（诊断文案与标签用）。
  bool lastResolveNetease = false;

  static const String _kSource = 'app.source';
  AppSource source = AppSource.kugou;
  static AppSource _loadSource() =>
      AppSource.fromName(Prefs.getString(_kSource));
  void selectSource(AppSource s) {
    if (source == s) return;
    source = s;
    Prefs.putString(_kSource, s.name);
    notifyListeners();
  }
  List<Song> favorites = [];
  List<Song> recent = [];
  PlayMode playMode = PlayMode.sequence;
  bool _cloudSynced = false;

  /// 云端「我喜欢」同步失败回调，UI 用它给出可见提示（成功时不回调）。
  void Function(bool ok, String note)? onCloudFav;

  /// 云端「我喜欢」合并完成回调：歌单列表可能后到，用它再做一次对齐。
  void Function()? onFavSynced;

  final DownloadStore? _download;
  final PlaylistStore? _playlists;

  PlayerStore({required this.handler, DownloadStore? download, PlaylistStore? playlists})
      : _download = download,
        _playlists = playlists {
    source = _loadSource();
    handler.onPlay = () => player.play();
    handler.onPause = () => player.pause();
    handler.onNext = () async => next();
    handler.onPrev = () async => prev();
    handler.onSeek = (pos) async => seekTo(pos.inMilliseconds / 1000.0);
    handler.onCycleMode = () async {
      cyclePlayMode();
    };
    handler.onFavorite = () async {
      final s = current;
      if (s != null) toggleFavorite(s);
    };
    _restore();
    _tick = Timer.periodic(const Duration(milliseconds: 200), (_) {
      if (!player.playing) return;
      _syncFromPlayer();
    });
    player.positionStream.listen((_) => _syncFromPlayer());
    player.durationStream.listen((d) {
      duration = (d?.inMilliseconds ?? 0) / 1000.0;
      notifyListeners();
    });
    player.playerStateStream.listen((st) {
      isPlaying = st.playing;
      if (st.processingState == ProcessingState.completed) {
        if (playMode == PlayMode.repeatOne) {
          _replay();
        } else {
          next();
        }
      }
      notifyListeners();
    });
  }

  List<Song> get queue => List.unmodifiable(_queue);
  int get index => _index;
  bool get hasCurrent => current != null;

  // MARK: - 队列与控制

  void play(List<Song> queue, int startAt) {
    if (queue.isEmpty) return;
    _queue
      ..clear()
      ..addAll(queue);
    _index = startAt.clamp(0, queue.length - 1);
    _playCurrent();
  }

  void toggle() {
    if (player.playing) {
      player.pause();
    } else {
      player.play();
    }
    isPlaying = player.playing;
    notifyListeners();
  }

  void prev() {
    if (_index > 0) {
      _index--;
      _playCurrent();
    }
  }

  void next() {
    if (_queue.isEmpty) return;
    if (playMode == PlayMode.shuffle) {
      if (_queue.length > 1) {
        var n = _index;
        while (n == _index) {
          n = Random().nextInt(_queue.length);
        }
        _index = n;
      }
      _playCurrent();
    } else {
      if (_index < _queue.length - 1) {
        _index++;
        _playCurrent();
      }
    }
  }

  void cyclePlayMode() {
    playMode = playMode.next();
    handler.setPlayMode(playMode);
    notifyListeners();
  }

  void seekTo(double sec) {
    player.seek(Duration(milliseconds: (sec * 1000).round()));
    progress = sec;
    _seekTarget = sec;
    _seekAtMs = DateTime.now().millisecondsSinceEpoch;
    _refreshLyricIndex();
    notifyListeners();
  }

  // seek 后播放器位置异步追上目标；追上之前不允许旧位置覆盖进度与歌词。
  void _syncFromPlayer() {
    final pos = player.position.inMilliseconds / 1000.0;
    if (_seekTarget != null) {
      final elapsed = DateTime.now().millisecondsSinceEpoch - _seekAtMs;
      final settled = (pos - _seekTarget!).abs() <= 0.4;
      if (!settled && elapsed < 3000) return;
      _seekTarget = null;
    }
    progress = pos;
    _refreshLyricIndex();
    notifyListeners();
  }

  void selectQuality(AudioQuality q) {
    if (quality == q) return;
    quality = q;
    Prefs.putInt(_kQuality, q.rawValue);
    // 手动切档：队列里有在播曲目时按新档位重新取址重播；否则只记录档位。
    if (_queue.isNotEmpty && current != null) _playCurrent();
    notifyListeners();
  }

  // MARK: - 收藏 / 最近播放（本地内存；云端双向同步后续接入）

  String _hashKey(Song song) => song.isNetease
      ? 'netease:${song.neteaseId > 0 ? song.neteaseId : song.id}'
      : ((song.kugouHash?.toLowerCase().isNotEmpty ?? false)
          ? song.kugouHash!.toLowerCase()
          : song.id.toString());

  bool isFavorite(Song song) => favorites.any((f) => _hashKey(f) == _hashKey(song));

  /// 切换收藏，返回切换后是否为已收藏。本地先落，云端异步同步；失败不影响本地，但会回调 UI 提示。
  bool toggleFavorite(Song song) {
    final existed = isFavorite(song);
    favorites = existed
        ? favorites.where((f) => _hashKey(f) != _hashKey(song)).toList()
        : [song, ...favorites];
    _persistFavorites();
    handler.setFavorite(!existed);
    notifyListeners();
    // 网易云曲目只落本地收藏，不写酷狗「我喜欢」云端。
    if (song.isNetease) return !existed;
    // 本地收藏与「我喜欢」歌单同源，点爱心即刻镜像（未登录时云端写入本就跳过）。
    _playlists?.mirrorLikeSong(song, added: !existed);
    if (!existed) {
      KugouFavorites.addToCloud(song, (ok) {
        if (!ok) onCloudFav?.call(false, KugouFavorites.favNote);
      });
    } else {
      KugouFavorites.removeFromCloud(song, (ok) {
        if (!ok) onCloudFav?.call(false, KugouFavorites.favNote);
      });
    }
    return !existed;
  }

  /// 登录后拉取云端「我喜欢」，按 hash/id 与本地合并去重，云端曲目优先。
  DateTime _lastCloudTry = DateTime.fromMillisecondsSinceEpoch(0);

  void syncFavoritesFromCloud({bool force = false}) {
    if (_cloudSynced && !force) return;
    // 失败时 _cloudSynced 保持 false，页面重建会反复触发；加 60s 冷却避免请求风暴。
    final now = DateTime.now();
    if (!force && now.difference(_lastCloudTry).inSeconds < 60) return;
    _lastCloudTry = now;
    KugouFavorites.syncToCloudFavorites((cloud) {
      if (cloud == null) return;
      _cloudSynced = true;
      final merged = <Song>[];
      final keys = <String>{};
      for (final s in [...cloud, ...favorites]) {
        if (keys.add(_hashKey(s))) merged.add(s);
      }
      favorites = merged;
      _persistFavorites();
      // 本地有、云端没有的曲目回流补写，保证「我的收藏」能真正同步进「我喜欢」。
      final cloudKeys = <String>{};
      for (final s in cloud) {
        cloudKeys.add(_hashKey(s));
      }
      final missing = merged
          .where((s) => !cloudKeys.contains(_hashKey(s)))
          .take(20)
          .toList();
      for (var i = 0; i < missing.length; i++) {
        final s = missing[i];
        Future.delayed(Duration(milliseconds: 900 * (i + 1)), () {
          KugouFavorites.addToCloud(s, (_) {});
        });
      }
      // 同步把「我喜欢」歌单整体对齐到同一份曲目，避免卡片数字与收藏列表各说各话。
      _playlists?.setLikeSongs(merged);
      onFavSynced?.call();
      handler.setFavorite(current != null && isFavorite(current!));
      notifyListeners();
    });
  }

  /// 退出登录 / 换账号时重置：连冷却时间一起清掉，否则新账号登录后
  /// 会被上一个账号那次失败尝试的 60 秒冷却挡住，表现为登录了但收藏不出现。
  void resetCloudSync() {
    _cloudSynced = false;
    _lastCloudTry = DateTime.fromMillisecondsSinceEpoch(0);
  }

  void _addRecent(Song song) {
    recent = [song, ...recent.where((r) => r.id != song.id)].take(60).toList();
    _persistRecent();
  }

  // MARK: - 本地持久化（收藏 / 最近播放）

  static const _kFav = 'favorites';
  static const _kRecent = 'recent';

  void _restore() {
    favorites = _decodeList(Prefs.getString(_kFav));
    recent = _decodeList(Prefs.getString(_kRecent));
  }

  List<Song> _decodeList(String raw) {
    if (raw.isEmpty) return [];
    try {
      final arr = jsonDecode(raw) as List<dynamic>;
      return arr.whereType<Map<String, dynamic>>().map(Song.fromJson).toList();
    } catch (_) {
      return [];
    }
  }

  void _persistFavorites() => Prefs.putString(
      _kFav, jsonEncode(favorites.map((s) => s.toJson()).toList()));

  void _persistRecent() => Prefs.putString(
      _kRecent, jsonEncode(recent.map((s) => s.toJson()).toList()));

  // MARK: - 解析与播放

  void _playCurrent() {
    final song = _queue[_index];
    final old = current;
    if (old != null && _hashKey(old) != _hashKey(song)) {
      KugouFavorites.reportHistory(old);
    }
    final token = ++_playToken;
    current = song;
    handler.setFavorite(isFavorite(song));
    // 先把新曲目元数据推给系统会话，取址 / 换源期间通知卡片不被清空重建。
    handler.pushMediaItem(_mediaItem(song));
    _addRecent(song);
    errorText = null;
    lyric = [];
    activeLyricIndex = -1;
    currentLyricText = '';
    progress = 0.0;
    _seekTarget = null;
    duration = 0.0;
    nowPlayingText = '';
    lastFlacInfo = '';
    lastResolveNetease = false;

    final local = _localUri(song);
    if (local != null) {
      _playFile(local);
      _loadLocalLyric(song, token);
      return;
    }

    // 网易云歌曲：直接走网易云取址与歌词。
    if (song.isNetease) {
      lastResolveNetease = true;
      lastResolveLog = '网易云解析中…';
      notifyListeners();
      _resolveNetease(song, token);
      _loadLyric(song, token);
      return;
    }

    final hash = song.kugouHash;
    if (hash == null || hash.isEmpty) {
      errorText = '无可用音源';
      notifyListeners();
      return;
    }

    // 自动音源：无损/Hi-Res 档位先让网易云按歌名+歌手匹配补档，
    // 网易云给不到目标档位（例如没有 24bit 或未登录）再回退酷狗。
    if (source == AppSource.auto &&
        quality.wantsLossless &&
        NeteaseAuth.I.loggedIn) {
      lastResolveLog = '解析中…（自动音源）';
      notifyListeners();
      _tryNeteaseAuto(song, token, hash);
    } else {
      lastResolveLog = '解析中…';
      notifyListeners();
      _resolveKugou(song, token, hash);
    }
    _loadLyric(song, token);
  }

  /// 原有酷狗取址链（v15 修复后的降档重试全部保留）。
  void _resolveKugou(Song song, int token, String hash) {
    lastResolveNetease = false;
    KugouSigned.bestURL(
      hash,
      flacHash: song.kugouFlacHash,
      hiresHash: song.kugouHiresHash,
      target: quality,
      albumId: song.albumId ?? '',
      albumAudioId: song.albumAudioId,
      completion: (url, br, type) {
        if (token != _playToken) return;
        if (url != null) {
          _playUrl(url, br, type);
        } else {
          final raw = KugouSigned.lastRaw;
          final cut = raw.length < 80 ? raw.length : 80;
          final reason = KugouSigned.lastFailReason;
          errorText = reason.isNotEmpty
              ? '酷狗无法播放：$reason'
              : '解析失败：${raw.substring(0, cut)}';
          lastResolveLog = '${KugouSigned.attemptLog}${_qSummary()}';
          notifyListeners();
        }
      },
    );
  }

  /// 自动补档：匹配网易云版本并请求目标档位；只有拿到 >= 目标档位才采用，
  /// 否则回退酷狗，避免用网易云的 16bit 换掉酷狗的 24bit。
  Future<void> _tryNeteaseAuto(Song song, int token, String hash) async {
    NeteaseAPI.attemptLog = '';
    final match = await NeteaseAPI.matchSong(
      song.name,
      song.artist,
      cookie: NeteaseAuth.I.cookie,
    );
    if (token != _playToken) return;
    if (match != null) {
      final r = await NeteaseAPI.bestURL(
        match,
        quality,
        cookie: NeteaseAuth.I.cookie,
      );
      if (token != _playToken) return;
      final ok = quality == AudioQuality.hires
          ? (r.level == 'jymaster' || r.level == 'hires' || r.level == 'sky')
          : (r.level == 'jymaster' ||
              r.level == 'hires' ||
              r.level == 'lossless' ||
              r.level == 'sky');
      if (r.url != null && r.code == 200 && ok && !r.trial) {
        await _playNetease(song, r, token, autoMatched: match);
        return;
      }
    }
    if (token != _playToken) return;
    lastResolveLog = '解析中…';
    notifyListeners();
    _resolveKugou(song, token, hash);
  }

  Future<void> _resolveNetease(Song song, int token) async {
    NeteaseAPI.attemptLog = '';
    final r = await NeteaseAPI.bestURL(
      song,
      quality,
      cookie: NeteaseAuth.I.cookie,
    );
    if (token != _playToken) return;
    if (r.url == null || r.code != 200) {
      errorText = NeteaseAuth.I.loggedIn
          ? '网易云无可用地址（${NeteaseAPI.attemptLog.trim()}）'
          : '网易云未登录或权益不足，请到「音乐库 → 网易云账号」登录';
      lastResolveLog = '网易云：${NeteaseAPI.attemptLog.isEmpty ? '无地址' : NeteaseAPI.attemptLog.trim()}';
      notifyListeners();
      return;
    }
    await _playNetease(song, r, token);
  }

  String _neteaseTierName(NeteaseUrlResult r) {
    switch (r.level) {
      case 'jymaster':
        return '母带';
      case 'hires':
        return 'Hi-Res';
      case 'lossless':
        return '无损';
      case 'exhigh':
        return '极高';
      case 'higher':
        return '高';
      case 'standard':
        return '标准';
    }
    if (r.isFlac) return '无损';
    final kb = r.br > 10000 ? r.br ~/ 1000 : r.br;
    if (kb >= 300) return '极高';
    if (kb >= 180) return '高';
    return '标准';
  }

  Future<void> _playNetease(Song song, NeteaseUrlResult r, int token,
      {Song? autoMatched}) async {
    final url = r.url;
    if (url == null) return;
    lastResolveNetease = true;
    try {
      await player.setAudioSource(AudioSource.uri(Uri.parse(url)));
      await player.play();
      lastPlayedUrl = url;
      handler.pushMediaItem(_mediaItem(song));
      final base = _neteaseTierName(r);
      final kb = r.br > 10000 ? r.br ~/ 1000 : r.br;
      _setNowPlaying(kb > 0 ? '$base ${kb}k' : base);
      final mode = autoMatched != null ? '自动补档·网易云' : '网易云';
      final log = NeteaseAPI.attemptLog.trim();
      lastResolveLog =
          '$mode ${r.level}${kb > 0 ? ' ${kb}k' : ''}${log.isEmpty ? '' : ' · $log'}';
      if (r.isFlac) {
        _refineNeteaseFlacLabel(url, token, r);
      }
      notifyListeners();
    } catch (e) {
      errorText = '播放出错：$e';
      notifyListeners();
    }
  }

  Future<void> _refineNeteaseFlacLabel(
      String url, int token, NeteaseUrlResult r) async {
    final info = await FlacProbe.read(url);
    if (info == null || token != _playToken) return;
    lastFlacInfo = info.fullText;
    final tier = r.level == 'jymaster'
        ? '母带'
        : (info.isHiRes ? 'Hi-Res' : '无损');
    _setNowPlaying('$tier ${info.bitsText}');
    lastResolveLog = '$lastResolveLog · FLAC ${info.fullText}';
    notifyListeners();
  }

  Future<void> _playFile(String uri) async {
    final song = current;
    if (song == null) return;
    await player.setAudioSource(AudioSource.file(uri));
    await player.play();
    _setNowPlaying('本地文件');
    lastResolveLog = '本地文件（已下载，不重新取址）';
    lastFlacInfo = '';
    lastPlayedUrl = '本地文件：$uri';
    handler.pushMediaItem(_mediaItem(song));
    notifyListeners();
  }

  Future<void> _playUrl(String url, int br, String type) async {
    final song = current;
    if (song == null) return;
    final token = _playToken;
    // 回包可能带多个 CDN（url + backupUrl）：首个连不上就换下一个，别整首播不了。
    final candidates = <String>[
      url,
      ...KugouSigned.lastCandidates.where((u) => u.isNotEmpty && u != url),
    ];
    Object? lastError;
    var switched = 0;
    for (final u in candidates) {
      if (token != _playToken) return;
      try {
        await player.setAudioSource(AudioSource.uri(Uri.parse(u)));
        await player.play();
        lastPlayedUrl = u;
        lastResolveNetease = false;
        handler.pushMediaItem(_mediaItem(song));
        final hiresHash = song.kugouHiresHash;
        _setNowPlaying(_tierLabel(type, br,
            servedHash: KugouSigned.lastServedHash, hiresHash: hiresHash));
        final kb = br > 10000 ? br ~/ 1000 : br;
        final base = KugouSigned.attemptLog.isEmpty ? '$type ${kb}kbps' : KugouSigned.attemptLog;
        lastResolveLog = '$base${switched > 0 ? ' · 换线$switched次 ' : ''}${_qSummary()}';
        lastError = null;
        if (_isFlacType(type)) {
          _refineFlacLabel(u, token, br, hiresHash);
        }
        break;
      } catch (e) {
        lastError = e;
        switched++;
      }
    }
    if (lastError != null) {
      errorText = '播放出错：$lastError';
    }
    notifyListeners();
  }

  /// 无损流：读 FLAC 头的真实位深/采样率，把「无损」改成「无损 16bit」或「Hi-Res 24bit」。
  ///
  /// 酷狗 24bit 文件的码率 796~3032kbps、16bit 699~1411kbps，区间完全重叠，
  /// 码率阈值判不出来；位深是唯一可靠依据。已知 hash_high 且回包 hash 与之一致时
  /// 标签已经是 Hi-Res，就不再发这次请求。
  Future<void> _refineFlacLabel(
      String url, int token, int br, String? hiresHash) async {
    final served = KugouSigned.lastServedHash;
    if (hiresHash != null &&
        hiresHash.isNotEmpty &&
        served.isNotEmpty &&
        served == hiresHash.toUpperCase()) {
      return;
    }
    final info = await FlacProbe.read(url);
    if (info == null || token != _playToken) return;
    lastFlacInfo = info.fullText;
    _setNowPlaying(_flacSpecLabel(info, br));
    final sep = lastResolveLog.isEmpty ? '' : ' · ';
    lastResolveLog = '$lastResolveLog$sep FLAC ${info.fullText}';
    notifyListeners();
  }

  /// 播放页「音质诊断」用的整段说明：这次走了哪档、回包 hash 是否等于 hash_high、
  /// FLAC 真实位深、实际播放地址。掉音质时看这一段就能分清是曲库没有还是请求降级。
  String get diagnosticText {
    if (lastResolveNetease) {
      final auth = NeteaseAuth.I;
      final buf = StringBuffer();
      buf.writeln('当前显示：${nowPlayingText.isEmpty ? quality.title : nowPlayingText}');
      buf.writeln('请求档位：${quality.title} · ${quality.detail}');
      buf.writeln(
          '音源：网易云${auth.loggedIn ? (auth.isVip ? '（账号 VIP）' : '（账号非 VIP）') : '（未登录，仅低档/试听）'}');
      buf.writeln('取址过程：${NeteaseAPI.attemptLog.isEmpty ? '一次到档（无降级）' : NeteaseAPI.attemptLog.trim()}');
      buf.writeln('解析记录：$lastResolveLog');
      if (lastFlacInfo.isNotEmpty) buf.writeln('FLAC 头：$lastFlacInfo');
      buf.writeln(lastPlayedUrl.isEmpty
          ? '播放地址：（本次进程没重新取址）'
          : '播放地址：$lastPlayedUrl');
      return buf.toString().trimRight();
    }
    final song = current;
    final isHiresShowing = nowPlayingText.toUpperCase().contains('HI-RES');
    final hires = (song?.kugouHiresHash ?? '').toUpperCase();
    final served = KugouSigned.lastServedHash;
    final buf = StringBuffer();
    buf.writeln('当前显示：${nowPlayingText.isEmpty ? quality.title : nowPlayingText}');
    buf.writeln('请求档位：${quality.title} · ${quality.detail}');
    buf.writeln('取址过程：${KugouSigned.attemptLog.isEmpty ? '一次到档（无降级）' : KugouSigned.attemptLog.trim()}');
    buf.writeln('取址凭证：${KugouSigned.hasUserAuth ? '已登录账号（概念版 3116）' : '匿名种子（概念版 3116）'}');
    if (KugouSigned.lastErrorCode != 0) {
      buf.writeln('服务端错误：${KugouSigned.lastErrorCode} ${KugouSigned.lastErrorMessage}');
      buf.writeln('原因：${KugouSigned.lastFailReason}');
    }
    buf.writeln('回包 hash：${served.isEmpty ? '（无）' : served}');
    if (hires.isNotEmpty) {
      buf.writeln('hash_high：$hires');
      buf.writeln(served.isNotEmpty && served == hires
          ? '判定：回包就是 24bit 那一路 → Hi-Res 成立'
          : '判定：回包 ≠ hash_high → 这一档被服务端换成了别的版本');
    } else {
      buf.writeln('hash_high：（该曲接口没给，服务端按曲目族解析）');
    }
    if (lastFlacInfo.isNotEmpty) buf.writeln('FLAC 头：$lastFlacInfo');
    buf.writeln('码率：${KugouSigned.lastServedBytes > 0 ? '${(KugouSigned.lastServedBytes / 1024 / 1024).toStringAsFixed(1)}MB' : '（未知）'}');
    if (hires.isEmpty) {
      buf.writeln(isHiresShowing
          ? '提示：接口没给 hash_high，这次 Hi-Res 是靠 FLAC 头位深判定的。'
          : '提示：接口没给 hash_high；当前不是 Hi-Res，可能是该曲没有 24bit 母带。');
    }
    buf.writeln(lastPlayedUrl.isEmpty
        ? '播放地址：（本次进程没重新取址，可能是恢复播放或本地文件）'
        : '播放地址：$lastPlayedUrl');
    return buf.toString().trimRight();
  }

  static bool _isFlacType(String type) {
    final t = type.toUpperCase();
    return t.contains('FLAC') || t.contains('ALAC');
  }

  void _replay() {
    player.seek(Duration.zero);
    player.play();
  }

  Future<void> _loadLyric(Song song, int token) async {
    List<LyricLine> lines;
    if (song.isNetease) {
      final id = song.neteaseId > 0 ? song.neteaseId : song.id;
      lines = await NeteaseAPI.lyric(id);
    } else {
      final hash = song.kugouHash;
      if (hash == null || hash.isEmpty) return;
      lines = await KugouAPI.lyric(hash, song.durationMs);
    }
    if (token != _playToken) return;
    lyric = lines;
    notifyListeners();
  }

  // 本地下载曲目优先读已落盘的歌词；旧条目没存过时再回退网络。
  void _loadLocalLyric(Song song, int token) {
    final item = _download?.localItem(song);
    final lines = item?.lyric ?? const [];
    if (lines.isNotEmpty) {
      lyric = lines;
      activeLyricIndex = -1;
      _refreshLyricIndex();
      notifyListeners();
      return;
    }
    _loadLyric(song, token);
  }

  void _refreshLyricIndex() {
    if (lyric.isEmpty) return;
    final idx = lyric.lastIndexWhere((l) => l.time <= progress + 0.06);
    if (idx != activeLyricIndex) {
      activeLyricIndex = idx;
      final line = idx >= 0 ? lyric[idx].text.trim() : '';
      if (line != currentLyricText) {
        currentLyricText = line;
        final song = current;
        if (song != null) {
          // 渠道已静音，同 ID 更新通知不会响铃；歌词行刷新到锁屏 / 通知副标题。
          handler.pushMediaItem(_mediaItem(song, lyricLine: line));
        }
      }
    }
  }

  /// 本地已下载文件优先回放；无本地文件返回 null 走网络取址。
  String? _localUri(Song song) => _download?.validatedLocal(song);

  // MARK: - 档位标签

  /// 档位名。无损不再用码率猜 Hi-Res：改由回包 hash 是否等于 hash_high 判定，
  /// 拿不到 hash_high 时先给「无损」，随后 [_refineFlacLabel] 读 FLAC 头再纠正。
  String _tierName(String type, int br,
      {String? servedHash, String? hiresHash}) {
    final t = type.toLowerCase();
    final kb = br > 10000 ? br ~/ 1000 : br;
    if (t.contains('flac') || t.contains('alac')) {
      final hi = servedHash != null &&
          servedHash.isNotEmpty &&
          hiresHash != null &&
          hiresHash.isNotEmpty &&
          servedHash.toUpperCase() == hiresHash.toUpperCase();
      return hi ? 'Hi-Res' : '无损';
    }
    if (t.contains('5.1') || t.contains('ac3') || t.contains('eac3')) return '环绕';
    if (kb >= 300) return '极高';
    if (kb >= 180) return '高';
    return '标准';
  }

  String _tierLabel(String type, int br,
      {String? servedHash, String? hiresHash}) {
    final name = _tierName(type, br, servedHash: servedHash, hiresHash: hiresHash);
    final kb = br > 10000 ? br ~/ 1000 : br;
    if (name == 'Hi-Res') return kb > 0 ? 'Hi-Res ${kb}k' : 'Hi-Res';
    if (kb > 0) return '$name ${kb}k';
    return name;
  }

  /// FLAC 头解析后的标签：`无损 16bit` / `Hi-Res 24bit`。
  /// 采样率、声道、码率留给诊断条，芯片只有一行字宽。
  String _flacSpecLabel(FlacInfo info, int br) {
    final name = info.isHiRes ? 'Hi-Res' : '无损';
    return '$name ${info.bitsText}';
  }

  String _qSummary() => '';

  /// 锁屏 / 通知封面用高清尺寸；列表缩略图仍走 240，省流量。
  static String hdCover(String url) =>
      url.replaceAll('/stdmusic/240/', '/stdmusic/500/');

  /// 锁屏 / 通知栏 / 蓝牙（AVRCP）元数据。
  /// 蓝牙车机基本只认 title / artist 两个槽，这里把当前歌词写进 title，
  /// 车机才能像第三方播放器那样滚出歌词；歌名退到 album 槽，保证不丢。
  /// vivo 锁屏正文读 artist 槽（不读 displaySubtitle），歌词同样保持在 artist /
  /// displaySubtitle；歌手放到小字行 displayDescription。无歌词时全部回退原值。
  MediaItem _mediaItem(Song song, {String? lyricLine}) {
    final line = lyricLine?.trim() ?? '';
    final hasLine = line.isNotEmpty;
    final mainTitle =
        song.artist.isEmpty ? song.name : '${song.name} - ${song.artist}';
    final cover =
        song.picURL.isEmpty ? null : Uri.tryParse(hdCover(song.picURL));
    return MediaItem(
      id: song.kugouHash?.isNotEmpty == true
          ? song.kugouHash!
          : song.id.toString(),
      // 对齐酷狗：第一行「歌名-歌手」，第二行当前歌词句（蓝牙 AVRCP 读 TITLE/ARTIST，
      // 锁屏与通知读 DISPLAY_* 与字幕，两处同源）。无歌词时回退成「歌名 / 歌手」。
      title: hasLine ? mainTitle : song.name,
      artist: hasLine ? line : song.artist,
      displayTitle: hasLine ? mainTitle : song.name,
      displaySubtitle: hasLine ? line : song.artist,
      displayDescription: song.artist,
      // 车机若支持第三行（album），显示歌名，避免歌名被歌词顶掉后无处可看。
      album: hasLine ? song.name : song.album,
      artUri: cover,
      duration: Duration(milliseconds: song.durationMs),
      extras: {
        'hash': song.kugouHash,
        'fileId': song.fileId,
      },
    );
  }

  @override
  void dispose() {
    _tick?.cancel();
    player.dispose();
    super.dispose();
  }
}
