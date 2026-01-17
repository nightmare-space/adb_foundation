import 'dart:async';
import 'dart:typed_data';

/// 包装一个可以监听流，可以写入数据，可以关闭的shell会话
/// A shell session that can listen to streams, write data, and be closed
class ShellSession {
  final Stream<Uint8List> output;
  final void Function(Uint8List data) write;
  final void Function() close;

  ShellSession({
    required this.output,
    required this.write,
    required this.close,
  });
}

class CloseAble {
  final void Function() close;

  CloseAble({required this.close});
}

mixin AdbDeviceAbility {
  /// 在目标设备上运行 shell 命令
  /// Runs a shell command on the target device
  Future<String> runShell(String cmd, {String? password});

  /// 打开一个交互式的 shell 会话
  /// Opens an interactive shell session
  Future<ShellSession> openShellSession({String? password});

  /// 推送文件到目标设备
  /// Pushes a file to the target device
  Future<bool> pushFile({
    required String sourcePath,
    required String targetPath,
    String? password,
  });

  /// 安装 apk 到目标设备
  /// Installs an apk to the target device
  Future<bool> installApk({
    required String apkPath,
    String? password,
  });

  /// 转发目标设备端口到本地
  /// Forwards a TCP port from the target device to the local machine
  Future<CloseAble> forwardTcpToService({required int localPort, required String remoteService});
}

abstract class AdbDevice with AdbDeviceAbility {
  String serial;
  String stat;

  /// unique id, write /data/local/tmp/nid
  String uid = '';

  /// password
  String password = '';

  /// product model, like Pixel 7 Pro
  String productModel = '';

  AdbDevice(this.serial, this.stat);

  @override
  bool operator ==(Object other) {
    if (other is! AdbDevice) {
      return false;
    }
    final AdbDevice adbDevice = other;
    return serial == adbDevice.serial;
  }

  @override
  int get hashCode => serial.hashCode;
}
