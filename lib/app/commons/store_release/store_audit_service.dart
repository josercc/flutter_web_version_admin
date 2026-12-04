import 'store_audit_models.dart';
import 'store_channel.dart';
import 'apkgo_cli.dart';
import 'asc_api.dart';
import 'store_release_config_store.dart';
import 'store_status_scraper.dart';

class StoreAuditService {
  StoreAuditService({
    StoreReleaseConfigStore? config,
    ApkgoCli? apkgo,
  })  : _config = config ?? StoreReleaseConfigStore.instance,
        _apkgo = apkgo ?? ApkgoCli();

  final StoreReleaseConfigStore _config;
  final ApkgoCli _apkgo;

  Future<List<StoreAuditResult>> auditChannels(
    List<StoreChannel> channels, {
    String? watchVersion,
  }) async {
    final ver = (watchVersion ?? _config.watchVersion).trim();
    final results = <StoreAuditResult>[];
    for (final channel in channels) {
      results.add(await auditOne(channel, watchVersion: ver));
    }
    return results;
  }

  Future<StoreAuditResult> auditOne(
    StoreChannel channel, {
    String? watchVersion,
  }) async {
    if (!channel.supportsAuditQuery) {
      return StoreAuditResult(
        channelId: channel.id,
        channelName: channel.name,
        status: StoreAuditStatus.unknown,
        consoleUrl: channel.consoleUrl,
        source: 'n/a',
        message: '该渠道不支持审核查询',
      );
    }

    if (channel.isIos) {
      return _auditIos(channel, watchVersion: watchVersion);
    }

    if (channel.statusStrategy == StoreStatusStrategy.scrape) {
      return StoreStatusScraper.scrape(channel);
    }

    // API：优先 apkgo audit；失败且允许 fallback / 无 apkgo 时走网页
    final available = await _apkgo.isAvailable();
    final canScrape = channel.scrapeFallback ||
        channel.statusStrategy == StoreStatusStrategy.scrape ||
        channel.statusUrl.trim().isNotEmpty;
    if (!available) {
      if (canScrape) {
        return StoreStatusScraper.scrape(channel);
      }
      return StoreAuditResult(
        channelId: channel.id,
        channelName: channel.name,
        status: StoreAuditStatus.error,
        consoleUrl: channel.consoleUrl,
        source: 'apkgo',
        message:
            '未找到 apkgo。请到「设置」或「安卓提审」页点「如何安装并配置 apkgo」',
      );
    }

    try {
      final out = await _apkgo.audit(
        store: channel.apkgoStore,
        packageName: _config.packageName,
      );
      if (!out.ok && canScrape) {
        return StoreStatusScraper.scrape(channel);
      }
      return _mapApkgoAudit(channel, out, watchVersion: watchVersion);
    } catch (e) {
      if (canScrape) {
        return StoreStatusScraper.scrape(channel);
      }
      return StoreAuditResult(
        channelId: channel.id,
        channelName: channel.name,
        status: StoreAuditStatus.error,
        consoleUrl: channel.consoleUrl,
        source: 'apkgo',
        message: '$e',
      );
    }
  }

  Future<StoreAuditResult> _auditIos(
    StoreChannel channel, {
    String? watchVersion,
  }) async {
    final api = AscApi(
      keyId: _config.ascKeyId,
      issuerId: _config.ascIssuerId,
      privateKeyPath: _config.ascPrivateKeyPath,
      appId: _config.ascAppId,
    );
    if (!api.isConfigured) {
      return StoreAuditResult(
        channelId: channel.id,
        channelName: channel.name,
        status: StoreAuditStatus.error,
        consoleUrl: channel.consoleUrl,
        source: 'asc',
        message: 'ASC 未配置（Key ID / Issuer / .p8）',
      );
    }
    try {
      // 审核状态需要看到已上架/审核中等全量状态，不能只拉可编辑版本。
      // 注意：getAppStoreVersions 默认按「可编辑优先」排序，审核查询绝不能直接取 first，
      // 否则会把更高版本的 DEVELOPER_REJECTED 盖过已上架的关注版本。
      final body = await api.getAppStoreVersions(editableOnly: false);
      final data = body['data'];
      if (data is! List || data.isEmpty) {
        return StoreAuditResult(
          channelId: channel.id,
          channelName: channel.name,
          status: StoreAuditStatus.unknown,
          consoleUrl: channel.consoleUrl,
          source: 'asc',
          message: '无版本数据',
        );
      }

      final versions = <({String version, String state, StoreAuditStatusLike like})>[];
      for (final raw in data) {
        if (raw is! Map) continue;
        final attrs = raw['attributes'] is Map
            ? Map<String, dynamic>.from(raw['attributes'] as Map)
            : <String, dynamic>{};
        final state =
            '${attrs['appStoreState'] ?? attrs['appVersionState'] ?? attrs['state'] ?? ''}'
                .trim();
        final version = '${attrs['versionString'] ?? ''}'.trim();
        if (version.isEmpty && state.isEmpty) continue;
        versions.add((
          version: version,
          state: state,
          like: parseAscVersionState(state),
        ));
      }
      if (versions.isEmpty) {
        return StoreAuditResult(
          channelId: channel.id,
          channelName: channel.name,
          status: StoreAuditStatus.unknown,
          consoleUrl: channel.consoleUrl,
          source: 'asc',
          message: '无版本数据',
        );
      }

      final online = versions
          .where((v) => v.like == StoreAuditStatusLike.released)
          .toList()
        ..sort((a, b) => AscApi.compareVersionDesc(a.version, b.version));
      final onlineVersion = online.isEmpty ? '' : online.first.version;

      final reviewing = versions
          .where(
            (v) =>
                v.like == StoreAuditStatusLike.reviewing ||
                v.like == StoreAuditStatusLike.approved,
          )
          .toList()
        ..sort((a, b) => AscApi.compareVersionDesc(a.version, b.version));
      final reviewingVersion =
          reviewing.isEmpty ? '' : reviewing.first.version;

      final watch = (watchVersion ?? '').trim();
      ({String version, String state, StoreAuditStatusLike like})? focus;
      if (watch.isNotEmpty) {
        for (final v in versions) {
          if (v.version == watch) {
            focus = v;
            break;
          }
        }
        if (focus == null) {
          return StoreAuditResult(
            channelId: channel.id,
            channelName: channel.name,
            status: StoreAuditStatus.unknown,
            onlineVersion: onlineVersion,
            reviewingVersion: reviewingVersion,
            consoleUrl: channel.consoleUrl,
            source: 'asc',
            message:
                '未找到关注版本 $watch（线上 ${onlineVersion.isEmpty ? '-' : onlineVersion}）',
          );
        }
      } else {
        // 未指定关注版本：按业务优先级选「当前最相关」条目，而不是可编辑优先。
        focus = _pickPrimaryAscVersion(versions);
      }

      final like = focus.like;
      final state = focus.state;
      final version = focus.version;
      // 被拒/撤回也要写入 reviewingVersion（与 apkgo 一致）。
      // 否则飞书「当前版本」会只剩 onlineVersion，看起来像线上版被拒。
      final focusReviewing =
          (like == StoreAuditStatusLike.reviewing ||
                  like == StoreAuditStatusLike.approved ||
                  like == StoreAuditStatusLike.rejected)
              ? version
              : '';
      return StoreAuditResult(
        channelId: channel.id,
        channelName: channel.name,
        status: _fromLike(like),
        onlineVersion: onlineVersion.isNotEmpty
            ? onlineVersion
            : (like == StoreAuditStatusLike.released ? version : ''),
        reviewingVersion:
            focusReviewing.isNotEmpty ? focusReviewing : reviewingVersion,
        consoleUrl: channel.consoleUrl,
        source: 'asc',
        message: state.isEmpty
            ? ''
            : 'ASC $version · $state',
      );
    } catch (e) {
      return StoreAuditResult(
        channelId: channel.id,
        channelName: channel.name,
        status: StoreAuditStatus.error,
        consoleUrl: channel.consoleUrl,
        source: 'asc',
        message: '$e',
      );
    }
  }

  /// 审核汇总用：审核中 > 待上架 > 被拒 > 已上架 > 其他；同优先级取版本号更大的。
  ({String version, String state, StoreAuditStatusLike like})
      _pickPrimaryAscVersion(
    List<({String version, String state, StoreAuditStatusLike like})> versions,
  ) {
    int rank(StoreAuditStatusLike like) {
      switch (like) {
        case StoreAuditStatusLike.reviewing:
          return 0;
        case StoreAuditStatusLike.approved:
          return 1;
        case StoreAuditStatusLike.rejected:
          return 2;
        case StoreAuditStatusLike.released:
          return 3;
        case StoreAuditStatusLike.unknown:
          return 4;
      }
    }

    final sorted = [...versions]..sort((a, b) {
        final r = rank(a.like).compareTo(rank(b.like));
        if (r != 0) return r;
        return AscApi.compareVersionDesc(a.version, b.version);
      });
    return sorted.first;
  }

  StoreAuditResult _mapApkgoAudit(
    StoreChannel channel,
    ApkgoAuditOutput out, {
    String? watchVersion,
  }) {
    final parsed = out.parsed;
    final state =
        '${parsed?['status'] ?? parsed?['state'] ?? ''}'.trim().toLowerCase();
    final detail = '${parsed?['detail'] ?? ''}'.trim();
    final err = '${parsed?['error'] ?? parsed?['message'] ?? ''}'.trim();
    final versionName = '${parsed?['version_name'] ?? ''}'.trim();

    var online =
        '${parsed?['onlineVersion'] ?? parsed?['online'] ?? ''}'.trim();

    // 优先用 apkgo 统一 state；detail 只用于撤回/上架等细化。
    var status = _statusFromApkgoState(state, detail: detail);
    if (status == StoreAuditStatus.unknown && out.raw.isNotEmpty) {
      status = _statusFromText(out.raw);
    }

    var reviewing = '';
    switch (status) {
      case StoreAuditStatus.released:
        if (online.isEmpty) online = versionName;
        break;
      case StoreAuditStatus.approved:
        reviewing = versionName;
        // 无 live 字段时，部分商店仍用 approved 表示在架；有 detail 上架语义已在上面转成 released
        break;
      case StoreAuditStatus.reviewing:
        reviewing = versionName;
        break;
      case StoreAuditStatus.rejected:
      case StoreAuditStatus.withdrawn:
        // 被拒/撤回也挂在 version_name 上，便于与关注版本比对。
        reviewing = versionName;
        break;
      default:
        break;
    }

    final resolved = out.ok ? status : StoreAuditStatus.error;
    final reasonText = detail.isNotEmpty
        ? detail
        : (err.isNotEmpty ? err : out.raw);
    final looksReject = resolved == StoreAuditStatus.rejected;

    String message;
    if (!out.ok) {
      message = err.isNotEmpty
          ? err
          : (out.raw.isEmpty
              ? 'apkgo audit 失败 exit=${out.exitCode}'
              : out.raw);
    } else if (status == StoreAuditStatus.unknown) {
      // 避免把整段 JSON 塞进飞书卡片（lark_md 容易渲染成空白）。
      message = detail.isNotEmpty
          ? detail
          : (state.isNotEmpty ? 'state=$state' : 'apkgo 未返回可识别状态');
    } else if (detail.isNotEmpty &&
        status != StoreAuditStatus.released &&
        status != StoreAuditStatus.reviewing) {
      message = detail;
    } else {
      message = '';
    }

    final watch = (watchVersion ?? '').trim();
    if (watch.isNotEmpty && out.ok) {
      final hitName = versionName == watch;
      final hitOnline = online == watch;
      if (!hitName && !hitOnline) {
        final onlineHint = online.isNotEmpty
            ? online
            : (versionName.isNotEmpty ? versionName : '-');
        return StoreAuditResult(
          channelId: channel.id,
          channelName: channel.name,
          status: StoreAuditStatus.unknown,
          consoleUrl: channel.consoleUrl,
          source: 'apkgo',
          message: '未找到关注版本 $watch（线上 $onlineHint）',
        );
      }

      // 关注版本仅命中线上、在审是别的版本：按「该版本已上架」展示，不把别人的在审态盖过来。
      if (hitOnline && !hitName) {
        final extra = reviewing.isNotEmpty && reviewing != watch
            ? '另有在审 $reviewing'
            : '';
        return StoreAuditResult(
          channelId: channel.id,
          channelName: channel.name,
          status: StoreAuditStatus.released,
          onlineVersion: online,
          consoleUrl: channel.consoleUrl,
          source: 'apkgo',
          message: extra,
        );
      }

      // 命中 version_name（在审/被拒/待上架等）：当前版本列优先展示关注版本。
      if (hitName &&
          (resolved == StoreAuditStatus.reviewing ||
              resolved == StoreAuditStatus.approved ||
              resolved == StoreAuditStatus.rejected ||
              resolved == StoreAuditStatus.withdrawn)) {
        reviewing = watch;
      }
    }

    return StoreAuditResult(
      channelId: channel.id,
      channelName: channel.name,
      status: resolved,
      onlineVersion: online,
      reviewingVersion: reviewing,
      consoleUrl: channel.consoleUrl,
      source: 'apkgo',
      message: message,
      rejectReason: looksReject ? reasonText : '',
    );
  }

  /// apkgo 统一 state：reviewing / approved / rejected / withdrawn / unknown。
  StoreAuditStatus _statusFromApkgoState(
    String state, {
    String detail = '',
  }) {
    final s = state.toLowerCase().trim();
    final d = detail.toLowerCase();
    switch (s) {
      case 'reviewing':
      case 'under_review':
        return StoreAuditStatus.reviewing;
      case 'approved':
        // apkgo 对多数安卓商店把「在架」也标成 approved。
        // 仅当 detail 明确「待上架/待发布」时才保留 approved，其余视为已上架。
        if (d.contains('待上架') ||
            d.contains('待发布') ||
            d.contains('待上线') ||
            (d.contains('pending') && d.contains('release'))) {
          return StoreAuditStatus.approved;
        }
        return StoreAuditStatus.released;
      case 'rejected':
        // OPPO 等：rejected + 开发者撤销原因 → 撤回
        if (d.contains('撤销') || d.contains('撤回')) {
          return StoreAuditStatus.withdrawn;
        }
        return StoreAuditStatus.rejected;
      case 'withdrawn':
        return StoreAuditStatus.withdrawn;
      case 'released':
      case 'online':
        return StoreAuditStatus.released;
      default:
        return StoreAuditStatus.unknown;
    }
  }

  StoreAuditStatus _statusFromText(String text) {
    final t = text.toLowerCase();
    // 优先识别撤回，避免「审核不通过 + 开发者撤销」被当成 rejected。
    if (t.contains('withdrawn') ||
        t.contains('开发者申请撤销') ||
        t.contains('开发者撤销') ||
        t.contains('已撤回') ||
        t.contains('已撤销') ||
        t.contains('撤回成功') ||
        t.contains('撤销成功')) {
      return StoreAuditStatus.withdrawn;
    }
    if (t.contains('reject') ||
        t.contains('未通过') ||
        t.contains('驳回') ||
        t.contains('失败')) {
      return StoreAuditStatus.rejected;
    }
    if (t.contains('reviewing') ||
        t.contains('审核中') ||
        t.contains('待审核') ||
        t.contains('under_review')) {
      return StoreAuditStatus.reviewing;
    }
    // 注意：不要用裸 "review"，否则会误伤 JSON 字段名等无关文本。
    if (t.contains('"state": "approved"') ||
        t.contains('"state":"approved"') ||
        (t.contains('pending') && t.contains('release'))) {
      return StoreAuditStatus.approved;
    }
    if (t.contains('released') ||
        t.contains('已上架') ||
        t.contains('for_sale') ||
        t.contains('上线') ||
        t.contains('上架')) {
      return StoreAuditStatus.released;
    }
    return StoreAuditStatus.unknown;
  }

  StoreAuditStatus _fromLike(StoreAuditStatusLike like) {
    switch (like) {
      case StoreAuditStatusLike.reviewing:
        return StoreAuditStatus.reviewing;
      case StoreAuditStatusLike.approved:
        return StoreAuditStatus.approved;
      case StoreAuditStatusLike.released:
        return StoreAuditStatus.released;
      case StoreAuditStatusLike.rejected:
        return StoreAuditStatus.rejected;
      case StoreAuditStatusLike.unknown:
        return StoreAuditStatus.unknown;
    }
  }
}
