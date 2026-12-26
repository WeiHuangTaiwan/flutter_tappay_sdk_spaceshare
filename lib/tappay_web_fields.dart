/// Unstyled, independently positioned inputs hosted by TapPay on Flutter Web.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'src/web_fields_stub.dart'
    if (dart.library.js_interop) 'src/web_fields_browser.dart';
import 'src/web_fields_types.dart';

export 'src/web_fields_types.dart'
    show TapPayWebFieldsStatus, TapPayWebPrimeResult, TapPayWebPrimeException;

/// Create once per checkout, share between all three fields, then dispose.
/// A page can have only one active set of TPDirect.card fields.
final class TapPayWebFieldsController {
  TapPayWebFieldsController({
    required int appId,
    required String appKey,
    required bool isSandbox,
    this.onStatusChanged,
    this.onValidityChanged,
    this.onLoadError,
  })  : _appId = appId,
        _appKey = appKey,
        _isSandbox = isSandbox;

  final int _appId;
  final String _appKey;
  final bool _isSandbox;
  final ValueChanged<TapPayWebFieldsStatus>? onStatusChanged;
  final ValueChanged<bool>? onValidityChanged;
  final ValueChanged<String>? onLoadError;

  static const _empty = (number: 1, expiry: 1, ccv: 1, canGetPrime: false);
  final _fields = <FieldKind, FieldMount>{};
  WebFieldsSession? _session;
  TapPayWebFieldsStatus _status = _empty;
  bool _ready = false;
  bool _disposed = false;

  bool get isAttached => _ready;
  TapPayWebFieldsStatus get status => _status;
  bool get canGetPrime => _ready && _status.canGetPrime;

  void _attach(_TapPayField field, Object element) {
    if (_disposed) throw StateError('TapPay controller was disposed.');
    if (_fields.containsKey(field._kind)) {
      throw StateError('Duplicate TapPay field: ${field._kind.field}.');
    }
    _fields[field._kind] = (
      element: element,
      placeholder: field.placeholder,
      style: field.style,
    );
    if (_fields.length == FieldKind.values.length) unawaited(_mount());
  }

  Future<void> _mount() async {
    final session = _session = WebFieldsSession();
    try {
      await session.mount(
        appId: _appId,
        appKey: _appKey,
        isSandbox: _isSandbox,
        fields: Map.unmodifiable(_fields),
        onUpdate: (next) {
          if (session != _session) return;
          _ready = true;
          final previous = _status;
          if (next == previous) return;
          _status = next;
          onStatusChanged?.call(next);
          if (session == _session && previous.canGetPrime != next.canGetPrime) {
            onValidityChanged?.call(next.canGetPrime);
          }
        },
      );
      if (session == _session) _ready = true;
    } catch (_) {
      if (session != _session) return;
      _disconnect();
      onLoadError?.call('Could not initialize TapPay Fields.');
    }
  }

  /// Request a prime only after the user confirms. The caller supplies the
  /// name and other order details to its own backend separately.
  Future<TapPayWebPrimeResult> getPrime() async {
    final session = _session;
    if (session == null || !canGetPrime) {
      throw StateError('TapPay Fields are not ready.');
    }
    final result = await session.getPrime();
    if (session != _session) {
      throw StateError('The card fields changed during the request.');
    }
    return result;
  }

  void _detach(FieldKind kind, Object? element) {
    if (element == null || _fields[kind]?.element != element) return;
    _fields.remove(kind);
    _disconnect();
  }

  void _disconnect() {
    _session?.close();
    _session = null;
    _ready = false;
    final previous = _status;
    _status = _empty;
    if (_disposed || previous == _empty) return;
    // Flutter can remove a platform view while the checkout is rebuilding.
    scheduleMicrotask(() {
      if (_disposed || _status != _empty) return;
      onStatusChanged?.call(_empty);
      if (previous.canGetPrime) onValidityChanged?.call(false);
    });
  }

  void dispose() {
    _disposed = true;
    _disconnect();
    _fields.clear();
  }
}

/// The parent provides finite dimensions and all surrounding decoration.
/// The placeholder and supported text styles are applied at SDK setup.
abstract class _TapPayField extends StatefulWidget {
  const _TapPayField(
    this._kind, {
    super.key,
    required this.controller,
    this.placeholder = '',
    this.style,
  });

  final FieldKind _kind;
  final TapPayWebFieldsController controller;
  final String placeholder;
  final TextStyle? style;

  @override
  State<_TapPayField> createState() => _TapPayFieldState();
}

class _TapPayFieldState extends State<_TapPayField> {
  Object? _element;

  @override
  void didUpdateWidget(_TapPayField oldWidget) {
    super.didUpdateWidget(oldWidget);
    final element = _element;
    if (element != null && oldWidget.controller != widget.controller) {
      oldWidget.controller._detach(oldWidget._kind, element);
      widget.controller._attach(widget, element);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!kIsWeb) return const SizedBox.shrink();
    return HtmlElementView.fromTagName(
      tagName: 'div',
      onElementCreated: (element) {
        if (!mounted) return;
        _element = element;
        widget.controller._attach(widget, element);
      },
    );
  }

  @override
  void dispose() {
    widget.controller._detach(widget._kind, _element);
    super.dispose();
  }
}

/// A parent-sized card number iframe, with no label or surrounding UI.
class TapPayCardNumberField extends _TapPayField {
  const TapPayCardNumberField({
    super.key,
    required super.controller,
    super.placeholder,
    super.style,
  }) : super(FieldKind.number);
}

/// A parent-sized expiry iframe.
class TapPayExpiryField extends _TapPayField {
  const TapPayExpiryField({
    super.key,
    required super.controller,
    super.placeholder,
    super.style,
  }) : super(FieldKind.expiry);
}

/// A parent-sized security code iframe.
class TapPaySecurityCodeField extends _TapPayField {
  const TapPaySecurityCodeField({
    super.key,
    required super.controller,
    super.placeholder,
    super.style,
  }) : super(FieldKind.securityCode);
}
