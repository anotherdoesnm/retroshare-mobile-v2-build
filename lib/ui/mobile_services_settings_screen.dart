import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:retroshare/common/mail_relay_preference.dart';
import 'package:retroshare/provider/auth.dart';
import 'package:retroshare_api_wrapper/retroshare.dart';

class MobileServicesSettingsScreen extends StatefulWidget {
  const MobileServicesSettingsScreen({super.key});

  @override
  State<MobileServicesSettingsScreen> createState() =>
      _MobileServicesSettingsScreenState();
}

class _MobileServicesSettingsScreenState
    extends State<MobileServicesSettingsScreen> {
  static const int _forumsServiceId = 0x0215;
  static const int _boardsServiceId = 0x0216;
  static const int _channelsServiceId = 0x0217;
  static const int _mailsServiceId = 0x0230;

  // RS_VS_DHT_* values from libretroshare retroshare/rspeers.h
  static const int _vsDhtOff = 0;
  static const int _vsDhtFull = 2;
  // libretroshare p3turtle default for MAX_TR_FORWARD_PER_SEC
  static const int _defaultTrForwardRate = 20;

  bool _isLoading = true;
  final Map<int, bool> _servicesEnabled = {};
  final Set<int> _servicesUpdating = {};

  String? _ownSslId;
  int _vsDisc = 2;
  bool? _dhtEnabled;
  bool _dhtUpdating = false;

  int _minTrForwardRate = 10;
  bool? _relayLimited;
  bool _relayUpdating = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadServices());
  }

  Future<void> _loadServices() async {
    try {
      final authToken =
          Provider.of<AccountCredentials>(context, listen: false).authtoken;
      if (authToken == null) return;
      for (final serviceId in const [
        _forumsServiceId,
        _channelsServiceId,
        _boardsServiceId,
        _mailsServiceId,
      ]) {
        final permissions =
            await RsServiceControl.getServicePermissions(serviceId, authToken);
        _servicesEnabled[serviceId] = permissions['mDefaultAllowed'] == true;
      }
      await _loadBatteryOptions(authToken);
    } catch (error) {
      debugPrint('Failed to load service permissions: $error');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not load mobile services.')),
        );
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  static int? _readInt(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value);
    return null;
  }

  Future<void> _loadBatteryOptions(AuthToken authToken) async {
    try {
      final ownSslId = await RsAccounts.getCurrentAccountId(authToken);
      if (ownSslId != null && ownSslId.isNotEmpty) {
        final response = await rsApiCall(
          '/rsPeers/getPeerDetails',
          authToken: authToken,
          params: {'sslId': ownSslId},
        );
        final det = response['det'];
        if (det is Map) {
          _ownSslId = ownSslId;
          _vsDisc = _readInt(det['vs_disc']) ?? _vsDisc;
          final vsDht = _readInt(det['vs_dht']);
          if (vsDht != null) _dhtEnabled = vsDht != _vsDhtOff;
        }
      }
    } catch (error) {
      debugPrint('Failed to load DHT state: $error');
    }

    try {
      final limits = await rsApiCall(
        '/rsTurtle/getMaxTRForwardRateLimits',
        authToken: authToken,
      );
      _minTrForwardRate = _readInt(limits['low']) ?? _minTrForwardRate;
      final current = await rsApiCall(
        '/rsTurtle/getMaxTRForwardRate',
        authToken: authToken,
      );
      final rate = _readInt(current['retval']);
      if (rate != null) _relayLimited = rate <= _minTrForwardRate;
    } catch (error) {
      debugPrint('Failed to load relay forward rate: $error');
    }
  }

  void _showError(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  Future<void> _setDhtEnabled(bool enabled) async {
    final sslId = _ownSslId;
    if (sslId == null) return;
    setState(() => _dhtUpdating = true);
    try {
      final authToken =
          Provider.of<AccountCredentials>(context, listen: false).authtoken;
      if (authToken == null) return;
      final response = await rsApiCall(
        '/rsPeers/setVisState',
        authToken: authToken,
        params: {
          'sslId': sslId,
          'vsDisc': _vsDisc,
          'vsDht': enabled ? _vsDhtFull : _vsDhtOff,
        },
      );
      if (response['retval'] != true) {
        throw Exception('setVisState returned ${response['retval']}');
      }
      if (mounted) setState(() => _dhtEnabled = enabled);
    } catch (error) {
      debugPrint('Failed to update DHT state: $error');
      _showError('Could not update DHT setting.');
    } finally {
      if (mounted) setState(() => _dhtUpdating = false);
    }
  }

  Future<void> _setRelayLimited(bool limited) async {
    setState(() => _relayUpdating = true);
    try {
      final authToken =
          Provider.of<AccountCredentials>(context, listen: false).authtoken;
      if (authToken == null) return;
      final rate = limited ? _minTrForwardRate : _defaultTrForwardRate;
      await rsApiCall(
        '/rsTurtle/setMaxTRForwardRate',
        authToken: authToken,
        params: {'max_tr_up_rate': rate},
      );
      final check = await rsApiCall(
        '/rsTurtle/getMaxTRForwardRate',
        authToken: authToken,
      );
      if (_readInt(check['retval']) != rate) {
        throw Exception('forward rate is ${check['retval']}, expected $rate');
      }
      if (mounted) setState(() => _relayLimited = limited);
    } catch (error) {
      debugPrint('Failed to update relay forward rate: $error');
      _showError('Could not update relaying setting.');
    } finally {
      if (mounted) setState(() => _relayUpdating = false);
    }
  }

  Future<void> _setServiceEnabled(int serviceId, bool enabled) async {
    setState(() => _servicesUpdating.add(serviceId));
    try {
      final authToken =
          Provider.of<AccountCredentials>(context, listen: false).authtoken;
      if (authToken == null) return;
      final success = await RsServiceControl.setServiceEnabled(
        serviceId,
        enabled,
        authToken,
      );
      if (!success) throw Exception('updateServicePermissions returned false');
      if (serviceId == _mailsServiceId) {
        await MailRelayPreference.setEnabled(enabled);
      }
      if (mounted) setState(() => _servicesEnabled[serviceId] = enabled);
    } catch (error) {
      debugPrint('Failed to update service permission: $error');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not update service setting.')),
        );
      }
    } finally {
      if (mounted) setState(() => _servicesUpdating.remove(serviceId));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Mobile Services')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 16),
          children: [
            _sectionHeader('Sync with friends'),
            _sectionCard([
              _serviceSwitch('Forums', _forumsServiceId),
              _serviceSwitch('Channels', _channelsServiceId),
              _serviceSwitch('Boards', _boardsServiceId),
            ]),
            _sectionHeader('Battery saving'),
            _sectionCard([
              _serviceSwitch(
                'Distant mail relay',
                _mailsServiceId,
                subtitle: 'Relay encrypted mail for friends',
                icon: Icons.mail_outline_rounded,
              ),
              _optionSwitch(
                icon: Icons.hub_outlined,
                title: 'DHT',
                subtitle: 'Find friends when their IP changes',
                value: _dhtEnabled,
                updating: _dhtUpdating,
                onChanged: _setDhtEnabled,
              ),
              _optionSwitch(
                icon: Icons.alt_route_rounded,
                title: 'Limit relaying for others',
                subtitle: 'Your own chats are not affected',
                value: _relayLimited,
                updating: _relayUpdating,
                onChanged: _setRelayLimited,
              ),
            ]),
          ],
        ),
      ),
    );
  }

  Widget _sectionHeader(String title) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 12, 8, 6),
      child: Text(
        title,
        style: theme.textTheme.titleSmall?.copyWith(
          color: theme.colorScheme.primary,
        ),
      ),
    );
  }

  Widget _sectionCard(List<Widget> tiles) {
    final theme = Theme.of(context);
    final children = <Widget>[];
    for (var i = 0; i < tiles.length; i++) {
      if (i > 0) children.add(const Divider(height: 1, indent: 56));
      children.add(tiles[i]);
    }
    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: theme.colorScheme.outlineVariant.withAlpha(128),
        ),
      ),
      child: Column(children: children),
    );
  }

  Widget _compactSwitch({
    required Widget leading,
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool>? onChanged,
  }) {
    return SwitchListTile(
      dense: true,
      visualDensity: VisualDensity.compact,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16),
      secondary: leading,
      title: Text(title),
      subtitle: Text(subtitle, maxLines: 2, overflow: TextOverflow.ellipsis),
      value: value,
      onChanged: onChanged,
    );
  }

  Widget _leadingIcon(IconData icon, bool updating) {
    return updating
        ? const SizedBox(
            width: 24,
            height: 24,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : Icon(icon);
  }

  Widget _optionSwitch({
    required IconData icon,
    required String title,
    required String subtitle,
    required bool? value,
    required bool updating,
    required ValueChanged<bool> onChanged,
  }) {
    final unavailable = value == null;
    return _compactSwitch(
      leading: _leadingIcon(icon, updating),
      title: title,
      subtitle: unavailable && !_isLoading ? 'Not available' : subtitle,
      value: value ?? false,
      onChanged: _isLoading || updating || unavailable ? null : onChanged,
    );
  }

  Widget _serviceSwitch(
    String title,
    int serviceId, {
    String subtitle = 'Sync with friends',
    IconData icon = Icons.sync_alt_rounded,
  }) {
    final updating = _servicesUpdating.contains(serviceId);
    return _compactSwitch(
      leading: _leadingIcon(icon, updating),
      title: title,
      subtitle: subtitle,
      value: _servicesEnabled[serviceId] ?? false,
      onChanged: _isLoading || updating
          ? null
          : (enabled) => _setServiceEnabled(serviceId, enabled),
    );
  }
}
