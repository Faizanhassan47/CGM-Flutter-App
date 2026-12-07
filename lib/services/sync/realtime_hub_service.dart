import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;

import '../../core/constants/app_config.dart';
import '../../core/utils/app_error_report.dart';
import '../../core/utils/app_log.dart';
import '../notifications/wellness_reminder_log.dart';

/// Socket.IO client for New_node `/hubs/glucose`.
/// Receives live glucose + alert / wellness notifications over WebSocket.
class RealtimeHubService {
  RealtimeHubService._();
  static final RealtimeHubService instance = RealtimeHubService._();

  io.Socket? _socket;
  String? _token;
  Timer? _reconnectTimer;
  int _reconnectAttempt = 0;
  void Function(Map<String, dynamic> payload)? onNotification;
  void Function(Map<String, dynamic> payload)? onGlucoseUpdate;

  bool get connected => _socket?.connected == true;

  Future<void> connect({required String accessToken}) async {
    final token = accessToken.trim();
    if (token.isEmpty) return;
    if (_socket?.connected == true && _token == token) return;

    try {
      await disconnect(clearToken: false);
      _token = token;

      final base = AppConfig.wsUrl.isNotEmpty
          ? AppConfig.wsUrl
          : AppConfig.apiBaseUrl;
      final origin = base.replaceAll(RegExp(r'/+$'), '');
      final url = '$origin/hubs/glucose';

      appLog('[WS] connecting $url');
      final socket = io.io(
        url,
        io.OptionBuilder()
            .setTransports(['websocket'])
            .enableForceNew()
            .enableReconnection()
            .setReconnectionAttempts(8)
            .setReconnectionDelay(2000)
            .setAuth({'token': token})
            .setExtraHeaders({'Authorization': 'Bearer $token'})
            .build(),
      );

      socket.onConnect((_) {
        _reconnectAttempt = 0;
        _reconnectTimer?.cancel();
        appLog('[WS] connected');
      });
      socket.onDisconnect((_) {
        appLog('[WS] disconnected');
        _scheduleReconnect();
      });
      socket.onConnectError((e) {
        reportAppError('RealtimeHub.connectError', e, StackTrace.current);
        _scheduleReconnect();
      });
      socket.onError((e) {
        reportAppError('RealtimeHub.socketError', e, StackTrace.current);
      });

      socket.on('ReceiveNotification', (data) {
        try {
          final map = _asMap(data);
          if (map == null) return;
          appLog(
            '[WS] ReceiveNotification ${map['title'] ?? map['alertType']}',
          );
          unawaited(_mirrorLog(map));
          onNotification?.call(map);
        } catch (e, stack) {
          reportAppError('RealtimeHub.ReceiveNotification', e, stack);
        }
      });

      socket.on('ReceiveGlucoseUpdate', (data) {
        try {
          final map = _asMap(data);
          if (map == null) return;
          appLog('[WS] ReceiveGlucoseUpdate ${map['glucoseValue']}');
          onGlucoseUpdate?.call(map);
          final alert = map['alert'];
          if (alert is Map) {
            final merged = <String, dynamic>{
              ...Map<String, dynamic>.from(alert),
              'glucoseValue': map['glucoseValue'],
              'patientUserId': map['userId'],
              'sensorId': map['sensorId'],
              'timestamp':
                  map['measurementTime'] ?? DateTime.now().toIso8601String(),
              'title': alert['title'] ?? 'Glucose alert',
              'message':
                  alert['message'] ??
                  '${alert['title'] ?? 'Alert'}: ${map['glucoseValue']} mg/dL',
            };
            unawaited(_mirrorLog(merged));
            onNotification?.call(merged);
          }
        } catch (e, stack) {
          reportAppError('RealtimeHub.ReceiveGlucoseUpdate', e, stack);
        }
      });

      _socket = socket;
      socket.connect();
    } catch (e, stack) {
      reportAppError('RealtimeHub.connect', e, stack);
      _scheduleReconnect();
    }
  }

  void _scheduleReconnect() {
    final token = _token;
    if (token == null || token.isEmpty) return;
    if (_reconnectTimer?.isActive == true) return;
    _reconnectAttempt = (_reconnectAttempt + 1).clamp(1, 6);
    final delay = Duration(seconds: 2 * _reconnectAttempt);
    _reconnectTimer = Timer(delay, () {
      unawaitedIsolated(
        'RealtimeHub.reconnect',
        () => connect(accessToken: token),
      );
    });
  }

  Future<void> disconnect({bool clearToken = true}) async {
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    final socket = _socket;
    _socket = null;
    if (clearToken) _token = null;
    if (socket == null) return;
    try {
      socket.clearListeners();
      socket.disconnect();
      socket.dispose();
    } catch (e, stack) {
      reportAppError('RealtimeHub.disconnect', e, stack);
    }
  }

  Future<void> joinFamily(int familyId) async {
    try {
      final socket = _socket;
      if (socket == null || !socket.connected || familyId <= 0) return;
      socket.emitWithAck('JoinFamily', familyId, ack: (data) {
        appLog('[WS] JoinFamily ack: $data');
      });
    } catch (e, stack) {
      reportAppError('RealtimeHub.joinFamily', e, stack);
    }
  }

  Map<String, dynamic>? _asMap(dynamic data) {
    if (data is Map<String, dynamic>) return data;
    if (data is Map) return Map<String, dynamic>.from(data);
    return null;
  }

  Future<void> _mirrorLog(Map<String, dynamic> map) async {
    final title = '${map['title'] ?? map['Title'] ?? 'Circle'}';
    final message =
        '${map['message'] ?? map['Message'] ?? map['body'] ?? ''}'.trim();
    final id =
        '${map['id'] ?? map['alertId'] ?? 'ws:${DateTime.now().millisecondsSinceEpoch}'}';
    try {
      await WellnessReminderLog.add(
        id: id.startsWith('alert:') ||
                id.startsWith('wellness:') ||
                id.startsWith('push:')
            ? id
            : 'ws:$id',
        title: title,
        message: message.isEmpty ? title : message,
        at: DateTime.tryParse('${map['timestamp'] ?? ''}') ?? DateTime.now(),
        severity: '${map['severity'] ?? 'Warning'}',
      );
    } catch (e, stack) {
      reportAppError('RealtimeHub.mirrorLog', e, stack);
    }
  }
}
