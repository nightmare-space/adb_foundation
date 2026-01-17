import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'package:adb_foundation/adb_foundation.dart';
import 'package:global_repository/global_repository_dart.dart' hide exec;

/// 有时候需要指定 adb 路径
/// Some time we need to specify adb path
String _adb = 'adb';
String get adb => _adb;

/// 设置 adb 路径
/// Set adb path
void setAdbPath(String path) {
  _adb = path;
}

bool _isPolling = false;

typedef AdbResultCallback = void Function(List<AdbDevice> data);

class AdbBinary {
  static final Set<AdbResultCallback> _callback = <AdbResultCallback>{};
  static Isolate? isolate;
  static ReceivePort? _receivePort;
  static String? _libPath;
  static String? _password;
  static Future<void> reconnectDevices(String ip, [String? port]) async {
    await disconnectDevice(ip);
    connectDevice(ip);
  }

  static Future<void> setDevicePassword(String? password) async {
    _password = password;
  }

  /// 给安卓用的，设置so库的位置
  /// 目前没用了，之前是动态编译才用的
  @Deprecated('useless')
  static void setLibraryPath(String? path) {
    _libPath = path;
  }

  static void addListener(AdbResultCallback listener) {
    _callback.add(listener);
  }

  static void removeListener(AdbResultCallback listener) {
    _callback.remove(listener);
  }

  static void _notifiAll(List<AdbDevice> data) {
    final listeners = List<AdbResultCallback>.from(_callback);
    final snapshot = List<AdbDevice>.unmodifiable(data);
    for (final call in listeners) {
      try {
        call(snapshot);
      } catch (e) {
        Log.e('Error in AdbResultCallback: $e');
      }
    }
  }

  static Future<void> handleResult(
    String? data, {
    void Function(String)? onError,
  }) async {
    final text = (data ?? '').trim();
    if (!text.startsWith('List of devices')) return;
    final lines = text.split('\n').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
    if (lines.length <= 1) return; // no devices
    // remove header
    // 删除 `List of devices attached`
    // Rmove `List of devices attached`
    final deviceLines = lines.sublist(1);
    final devices = <AdbDeviceBinary>[];
    for (final str in deviceLines) {
      final device = AdbDeviceBinary.parse(str);
      if (!device.isConnect) continue;
      devices.add(device);
    }
    if (devices.isEmpty) {
      _notifiAll(<AdbDevice>[]);
      return;
    }
    final futures = devices.map((device) async {
      try {
        final model = await device.getDeviceProductModel(password: _password);
        final uid = await device.getDeviceUniqueID(password: _password);
        device.productModel = model;
        device.uid = uid ?? '';
        if (_password != null) device.password = _password!;
        return device;
      } catch (e) {
        onError?.call(e.toString());
        return null;
      }
    }).toList();
    final results = await Future.wait(futures);
    final valid = results.whereType<AdbDeviceBinary>().toList();
    if (valid.isNotEmpty) {
      _notifiAll(valid);
    } else {
      _notifiAll(<AdbDevice>[]);
    }
  }

  /// 开始轮询列出设备
  /// Starts polling to list devices
  static Future<void> startPoolingListDevices({
    Duration duration = const Duration(milliseconds: 600),
    void Function(String)? onError,
  }) async {
    if (_isPolling) {
      return;
    }
    _isPolling = true;
    SendPort? sendPort;
    _receivePort = ReceivePort();
    _receivePort!.listen((dynamic msg) {
      if (sendPort == null) {
        sendPort = msg as SendPort?;
      } else {
        handleResult(msg, onError: onError);
      }
    });
    isolate = await Isolate.spawn(
      adbPollingIsolate,
      IsolateArgs(
        duration,
        _receivePort!.sendPort,
        RuntimeEnvir.packageName,
        _libPath,
      ),
    );
  }

  static Future<void> stopPoolingListDevices() async {
    if (!_isPolling) {
      return;
    }
    _isPolling = false;
    try {
      isolate?.kill(priority: Isolate.immediate);
      isolate = null;
    } catch (e) {
      Log.e('Failed to kill isolate: $e');
    }
    try {
      _receivePort?.close();
      _receivePort = null;
    } catch (e) {
      Log.e('Failed to close receive port: $e');
    }
  }

  static Future<bool> connectDevice(String ipAndPort) async {
    String cmd = '$adb connect $ipAndPort';
    final String result = await exec(cmd, useProcessRun: true);
    Log.v('connect devices result -> $result');
    // failed to connect to '240e:452:de06:478a:2763:981e:d0a5:fe4f:5555': Network is unreachabl
    if (result.contains('failed to authenticate')) {
      throw NeedAuthenticate();
      // TODO windows cannot connect
    } else if (result.contains(RegExp('Connection refused'))) {
      throw ConnectRefused();
    } else if (result.contains('already connected')) {
      // TODO 这里需要处理 offline 的时候
      throw AlreadyConnected();
    } else if (result.contains('connect')) {
      return true;
    }
    return false;
  }

  static Future<bool> pairDevice(String ipAndPort, String pairCode) async {
    String cmd = '$adb pair $ipAndPort $pairCode';
    final String result = await exec(cmd, useProcessRun: true);
    Log.v('pair devices result -> $result');
    if (result.contains('Successfully paired')) {
      return true;
    }
    return false;
  }

  static Future<bool> disconnectDevice(String ipAndPort) async {
    String result = await exec('$adb disconnect $ipAndPort', useProcessRun: true);
    return result.contains('disconnected');
  }
}

class IsolateArgs {
  final Duration duration;
  final SendPort sendPort;
  final String? package;
  // for android
  final String? libPath;
  IsolateArgs(this.duration, this.sendPort, this.package, this.libPath);
}

// 新isolate的入口函数
Future<void> adbPollingIsolate(IsolateArgs args) async {
  if (Platform.isIOS) {
    return;
  }
  // 实例化一个ReceivePort 以接收消息
  final ReceivePort receivePort = ReceivePort();
  RuntimeEnvir.initEnvirWithPackageName(args.package!);
  if (args.libPath != null) {
    RuntimeEnvir.put("PATH", '${args.libPath!}:${RuntimeEnvir.path}');
  }
  // 把它的sendPort发送给宿主isolate，以便宿主可以给它发送消息
  args.sendPort.send(receivePort.sendPort);
  Timer.periodic(args.duration, (timer) async {
    try {
      String result = await exec('adb devices', useProcessRun: true);
      args.sendPort.send(result);
    } catch (e) {
      Log.e('ADB polling error : ${e.toString()}');
    }
  });
}
