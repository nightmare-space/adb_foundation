import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:adb_dart/adb_dart.dart';
import 'package:signale/signale.dart';
import 'adb_device.dart';

/// 使用 adb 协议直接连接到设备获取到的设备信息
/// Device information obtained by directly connecting to the device using the adb protocol
class AdbDeviceRaw extends AdbDevice {
  AdbDeviceRaw(this.connection, super.serial, super.stat);
  AdbConnection connection;
  late ShellService shellService = ShellService(connection);

  @override
  Future<ShellSession> openShellSession({String? password}) async {
    ADBShellIO adbShellIO = await shellService.interactive();
    final controller = StreamController<Uint8List>(
      onCancel: () {
        adbShellIO.close();
      },
    );
    adbShellIO = await shellService.interactive();
    // String changeSizeCmd = 'stty cols ${interactiveTerminal.viewWidth} rows ${interactiveTerminal.viewHeight}\n';
    adbShellIO.listen(
      (event) {
        controller.add(utf8.encode(event));
      },
      onError: (e) {
        controller.addError(e);
      },
      onDone: () {
        controller.close();
      },
    );
    return ShellSession(
      output: controller.stream,
      write: (data) {
        adbShellIO.write(utf8.decode(data));
      },
      close: () {
        adbShellIO.close();
        controller.close();
      },
    );
  }

  @override
  Future<String> runShell(String cmd, {String? password}) async {
    return await shellService.exec(cmd);
  }

  @override
  Future<bool> pushFile({
    required String sourcePath,
    required String targetPath,
    String? password,
  }) async {
    final sync = SyncService(connection);
    try {
      SyncPushResult result = await sync.pushFile(
        sourcePath,
        targetPath,
        onProgress: (int sent, int total) {
          Log.i('Push progress: $sent / $total');
        },
      );
      // ${result.speedText}
      Log.i('Push file succeeded: ${result.speedText}.');
      return true;
    } catch (e) {
      Log.e('Push file failed: $e');
      rethrow;
    }
  }

  /// 不能直接返回 ForwardHandle，这个是 adb_dart 内部的类型，尽量解耦
  /// Cannot directly return ForwardHandle, this is an internal type of adb_dart, try to decouple
  @override
  Future<CloseAble> forwardTcpToService({required int localPort, required String remoteService}) async {
    try {
      final forward = ForwardService(connection);
      ForwardHandle forwardHandle = await forward.forwardTcpToService(
        localPort: localPort,
        remoteService: remoteService,
      );
      Log.i('forwarded success 127.0.0.1:$localPort -> $remoteService');
      return CloseAble(close: () {
        forwardHandle.stop();
      });
    } catch (e) {
      throw Exception('forward failed: $e');
    }
  }

  /// TODO
  /// 需要实现 adb install -t xxx.apk
  @override
  Future<bool> installApk({required String apkPath, String? password}) async {
    throw UnimplementedError();
  }
}


