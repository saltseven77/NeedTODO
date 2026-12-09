import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

String userMessage(Object error) {
  if (error is TlsException) return '安全连接暂时无法建立，请稍后重试；本机数据已保留';
  if (error is SocketException ||
      error is http.ClientException ||
      error is TimeoutException) {
    return '暂时无法连接服务，请稍后重试；本机数据已保留';
  }
  if (error is PlatformException ||
      error is Error ||
      error is FormatException) {
    return '暂时无法完成，请稍后重试';
  }
  return error.toString().replaceFirst('Exception: ', '');
}
