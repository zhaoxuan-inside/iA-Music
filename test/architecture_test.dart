/// 架构守卫测试——5 层 + app 组装根的机器强制守卫。
///
/// 分层与依赖规则：
/// * app/        → 组装根 + 全局壳 + 路由 + 主题装配（唯一允许 new base 实现）
/// * ui-service/ → 业务 UI 层（按业务域纵向隔离；禁 import base/、drift/）
/// * ui-base/    → 纯基础 UI 层（零 service、零 base、零 app、零 Riverpod）
/// * service/    → 业务层（按业务域隔离；纯 Dart，禁 Flutter / Riverpod / ui-*）
/// * abstract/   → 抽象层（通用业务能力与契约；禁 service / ui-* / Flutter UI）
/// * base/       → 基础层（OS/硬件/三方库封装；禁上层业务与 UI）
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

const List<String> _uiServiceDomains = [
  'lib/ui-service/detail/', // 共享组合容器（豁免域间禁令）
  'lib/ui-service/search/', // 共享组合容器（豁免域间禁令）
  'lib/ui-service/music/',
  'lib/ui-service/library/',
  'lib/ui-service/playlists/',
  'lib/ui-service/play/',
  'lib/ui-service/playing/',
  'lib/ui-service/played/',
  'lib/ui-service/listen/',
  'lib/ui-service/enrich/',
  'lib/ui-service/collect/',
  'lib/ui-service/plugins/',
  'lib/ui-service/settings/',
  'lib/ui-service/onboarding/',
];

final Map<String, List<String>> _forbidden = _buildForbidden();

Map<String, List<String>> _buildForbidden() {
  return <String, List<String>>{
    'lib/base/': [
      'lib/service/',
      'lib/ui-base/',
      'lib/ui-service/',
      'lib/app/app.dart',
      'lib/app/providers.dart',
      'lib/app/app_routes.dart',
      'lib/app/shell/',
      'lib/app/theme/',
    ],
    'lib/abstract/': [
      'lib/service/',
      'lib/ui-base/',
      'lib/ui-service/',
      'lib/app/app.dart',
      'lib/app/providers.dart',
      'lib/app/app_routes.dart',
      'lib/app/shell/',
      'lib/app/theme/',
      'package:flutter/material.dart',
      'package:flutter/widgets.dart',
      'package:flutter/cupertino.dart',
      'dart:ui',
    ],
    'lib/service/': [
      'lib/base/',
      'lib/ui-base/',
      'lib/ui-service/',
      'package:drift/',
      'package:flutter/',
      'package:flutter_riverpod/',
      'dart:ui',
    ],
    'lib/ui-base/': [
      'lib/base/',
      'lib/abstract/contracts/',
      'lib/abstract/repository/',
      'lib/abstract/media/',
      'lib/abstract/plugin_core/',
      'lib/abstract/settings/',
      'lib/service/',
      'lib/ui-service/',
      'lib/app/',
      'package:flutter_riverpod/',
      'package:drift/',
      'package:sqlite3/',
    ],
    'lib/ui-service/': [
      'lib/base/',
      'package:drift/',
      'package:sqlite3/',
    ],
  };
}

final RegExp _importRe = RegExp(
    r'''^\s*(?:import|export|part(?:\s+of)?)\s+['"]([^'"]+)['"]''',
    multiLine: true);

/// import URI → 归一化路径（parts 从 base 起步，.. 正确弹出父目录）。
String _normalize(String filePath, String uri) {
  if (uri.startsWith('package:ia_music/')) {
    return 'lib/${uri.substring('package:ia_music/'.length)}';
  }
  if (uri.startsWith('package:') || uri.startsWith('dart:')) {
    return uri;
  }
  final parts = [...filePath.split('/')..removeLast()];
  for (final seg in uri.split('/')) {
    if (seg == '..') {
      if (parts.isNotEmpty) {
        parts.removeLast();
      }
    } else if (seg != '.' && seg.isNotEmpty) {
      parts.add(seg);
    }
  }
  return parts.join('/');
}

void main() {
  test('5层架构分层 import 规则', () {
    final violations = <String>[];
    for (final layer in _forbidden.keys) {
      final dir = Directory(layer);
      if (!dir.existsSync()) {
        continue;
      }
      for (final file in dir.listSync(recursive: true)) {
        if (file is! File || !file.path.endsWith('.dart')) {
          continue;
        }
        final path = file.path.replaceAll(r'\', '/');
        for (final line in file.readAsLinesSync()) {
          final m = _importRe.firstMatch(line);
          if (m == null) {
            continue;
          }
          final uri = _normalize(path, m.group(1)!);
          for (final bad in _forbidden[layer]!) {
            if (uri.startsWith(bad)) {
              violations.add('$path: ${m.group(1)} (禁止 import $bad)');
            }
          }
        }
      }
    }
    expect(violations, isEmpty, reason: '分层规则被破坏：\n${violations.join('\n')}');
  });

  test('ui-service 域间页面禁互相 import', () {
    final violations = <String>[];
    for (final d in _uiServiceDomains) {
      final dir = Directory(d);
      expect(dir.existsSync(), isTrue, reason: '目录缺失: $d');
      if (d == 'lib/ui-service/detail/' || d == 'lib/ui-service/search/') {
        continue;
      }
      final forbiddenOthers = [
        for (final other in _uiServiceDomains)
          if (other != d &&
              other != 'lib/ui-service/detail/' &&
              other != 'lib/ui-service/search/')
            other,
      ];
      for (final file in dir.listSync(recursive: true)) {
        if (file is! File || !file.path.endsWith('.dart')) {
          continue;
        }
        final path = file.path.replaceAll(r'\', '/');
        for (final line in file.readAsLinesSync()) {
          final m = _importRe.firstMatch(line);
          if (m == null) {
            continue;
          }
          final uri = _normalize(path, m.group(1)!);
          if (uri.endsWith('_state.dart') ||
              uri.endsWith('/letter.dart') ||
              uri.endsWith('/process_failures.dart')) {
            continue;
          }
          for (final bad in forbiddenOthers) {
            if (uri.startsWith(bad)) {
              violations.add('$path: ${m.group(1)} (禁止跨业务域直接 import $bad)');
            }
          }
        }
      }
    }
    expect(violations, isEmpty, reason: '跨域页面耦合：\n${violations.join('\n')}');
  });
}
