import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 跨平台屏幕常亮（防休眠）引用计数控制器，零第三方原生插件。
class ScreenWakelock {
  ScreenWakelock._();

  static const MethodChannel _channel = MethodChannel('org.hancel.homeport/wakelock');
  static int _refCount = 0;

  @visibleForTesting
  static int get refCount => _refCount;

  /// 请求保持屏幕常亮（引用计数 0 -> 1 时触发原生通道）。
  static Future<void> acquire() async {
    _refCount++;
    if (_refCount == 1) {
      await _setKeepScreenOn(true);
    }
  }

  /// 释放屏幕常亮（引用计数 1 -> 0 时关闭原生常亮）。
  static Future<void> release() async {
    if (_refCount <= 0) {
      _refCount = 0;
      return;
    }
    _refCount--;
    if (_refCount == 0) {
      await _setKeepScreenOn(false);
    }
  }

  static Future<void> _setKeepScreenOn(bool enabled) async {
    try {
      await _channel.invokeMethod<void>('setKeepScreenOn', {'enabled': enabled});
    } on MissingPluginException {
      // 桌面端或测试环境中未注册平台通道时静默忽略
    } catch (_) {
      // 其他平台异常不影响业务流程
    }
  }

  @visibleForTesting
  static void resetForTest() {
    _refCount = 0;
  }
}
