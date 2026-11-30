import 'dart:io';

/// Parses a DNS upstream that sing-box can use for resolving a node's address.
/// Clash uses UDP for addresses without a scheme.
Uri? parseNodeDnsResolver(String value) {
  final address = value.trim();
  if (address.isEmpty || address.toLowerCase() == 'system') return null;
  if (InternetAddress.tryParse(address) != null) {
    return Uri(scheme: 'udp', host: address);
  }
  final uri = Uri.tryParse(
    address.contains('://') ? address : 'udp://$address',
  );
  if (uri == null ||
      !const {'udp', 'tcp', 'tls', 'https'}.contains(uri.scheme) ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment ||
      (uri.scheme != 'https' && uri.path.isNotEmpty) ||
      (uri.hasPort && (uri.port < 1 || uri.port > 65535))) {
    return null;
  }
  if (InternetAddress.tryParse(uri.host) == null &&
      !RegExp(
        r'^[a-z0-9][a-z0-9.-]*$',
        caseSensitive: false,
      ).hasMatch(uri.host)) {
    return null;
  }
  return uri;
}
