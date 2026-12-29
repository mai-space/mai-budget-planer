import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';

import '../../data/database_provider.dart';
import '../../data/repositories/settings_repository.dart';
import '../../l10n/l10n.dart';
import '../../sync/hub_scope.dart';
import '../../sync/hub_service.dart';
import '../../theme/app_theme.dart';

/// Text zu einem Einrichtungsfehler.
String hubErrorText(AppLocalizations l10n, Object error) => switch (error) {
  HubSetupException(reason: 'insecure') => l10n.hubErrInsecure,
  HubSetupException(reason: 'unreachable') => l10n.hubErrUnreachable,
  HubSetupException(reason: 'incompatible') => l10n.hubErrIncompatible,
  HubSetupException(reason: 'invalidLink') => l10n.hubErrInvalidLink,
  HubSetupException(reason: 'identityMismatch') => l10n.hubErrIdentity,
  HubSetupException(:final detail) => l10n.hubErrRejected(detail),
  _ => l10n.hubErrRejected('$error'),
};

/// Kurzstatus für Einstellungen und Kopf der Seite.
String hubStatusText(AppLocalizations l10n, HubService hub) {
  switch (hub.status) {
    case HubStatus.off:
      return l10n.hubOffSummary;
    case HubStatus.syncing:
      return l10n.hubStatusSyncing;
    case HubStatus.waitingForKeys:
      return l10n.hubStatusWaiting;
    case HubStatus.offline:
      return l10n.hubStatusOffline;
    case HubStatus.error:
      if (hub.lastError?.startsWith('identity:') ?? false) {
        return l10n.hubStatusIdentity;
      }
      return l10n.hubStatusError(hub.lastError ?? '');
    case HubStatus.idle:
      final at = hub.lastSyncAt;
      if (at == null) return l10n.hubStatusNever;
      return l10n.hubStatusIdle(DateFormat.yMd().add_Hm().format(at));
  }
}

/// Einstellungen → Familienserver: verbinden, Familie, Kopplung, KI.
class HubPage extends StatelessWidget {
  const HubPage({super.key});

  @override
  Widget build(BuildContext context) {
    final hub = HubScope.of(context);
    final l10n = context.l10n;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.hubTitle)),
      body: hub.connected
          ? _ConnectedView(hub: hub)
          : const _DisconnectedView(),
    );
  }
}

enum _ConnectMode { newAccount, invite, deviceLink, recover }

class _DisconnectedView extends StatelessWidget {
  const _DisconnectedView();

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    Widget option(
      _ConnectMode mode,
      IconData icon,
      String title,
      String hint,
    ) => Card(
      child: ListTile(
        leading: Icon(icon),
        title: Text(title),
        subtitle: Text(hint),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => _ConnectPage(mode: mode)),
        ),
      ),
    );
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Icon(
          Icons.cloud_sync_outlined,
          size: 48,
          color: theme.colorScheme.primary,
        ),
        const SizedBox(height: 12),
        Text(l10n.hubIntro, style: theme.textTheme.bodyMedium),
        const SizedBox(height: 16),
        option(
          _ConnectMode.invite,
          Icons.group_add_outlined,
          l10n.hubJoinInvite,
          l10n.hubJoinInviteHint,
        ),
        option(
          _ConnectMode.deviceLink,
          Icons.link,
          l10n.hubLinkApp,
          l10n.hubLinkAppHint,
        ),
        option(
          _ConnectMode.newAccount,
          Icons.person_add_alt,
          l10n.hubNewAccount,
          l10n.hubNewAccountHint,
        ),
        option(
          _ConnectMode.recover,
          Icons.key_outlined,
          l10n.hubRecover,
          l10n.hubRecoverHint,
        ),
      ],
    );
  }
}

class _ConnectPage extends StatefulWidget {
  const _ConnectPage({required this.mode});

  final _ConnectMode mode;

  @override
  State<_ConnectPage> createState() => _ConnectPageState();
}

class _ConnectPageState extends State<_ConnectPage> {
  final _server = TextEditingController();
  final _handle = TextEditingController();
  final _code = TextEditingController();
  final _link = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    for (final c in [_server, _handle, _code, _link]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _connect() async {
    final hub = HubScope.read(context);
    final db = DatabaseScope.of(context);
    final l10n = context.l10n;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      switch (widget.mode) {
        case _ConnectMode.newAccount:
          await hub.register(
            server: _server.text,
            handle: _handle.text,
            setupCode: _code.text,
          );
        case _ConnectMode.invite:
          await hub.register(
            server: '',
            handle: _handle.text,
            inviteLink: _link.text,
          );
        case _ConnectMode.deviceLink:
          await hub.joinWithDeviceLink(_link.text);
        case _ConnectMode.recover:
          await hub.recover(
            server: _server.text,
            handle: _handle.text,
            recoveryKey: _code.text,
          );
      }
      await hub.sync();
      // Beim ersten Start: Daten der Familie/anderer Geräte übernommen →
      // Einrichtung überspringen.
      final settings = SettingsRepository(db);
      if (!(await settings.get()).onboardingCompleted &&
          (await db.select(db.persons).get()).isNotEmpty) {
        await settings.completeOnboarding();
      }
      if (mounted) Navigator.of(context).popUntil((r) => r.isFirst);
    } catch (e) {
      setState(() => _error = hubErrorText(l10n, e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final mode = widget.mode;
    Widget field(
      TextEditingController c,
      String label, {
      String? hint,
      TextInputType? type,
      int lines = 1,
    }) => Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextField(
        controller: c,
        keyboardType: type,
        minLines: 1,
        maxLines: lines,
        autocorrect: false,
        decoration: InputDecoration(labelText: label, hintText: hint),
      ),
    );
    final title = switch (mode) {
      _ConnectMode.newAccount => l10n.hubNewAccount,
      _ConnectMode.invite => l10n.hubJoinInvite,
      _ConnectMode.deviceLink => l10n.hubLinkApp,
      _ConnectMode.recover => l10n.hubRecover,
    };
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (mode == _ConnectMode.newAccount || mode == _ConnectMode.recover)
            field(
              _server,
              l10n.hubServer,
              hint: 'https://hub.example.org',
              type: TextInputType.url,
            ),
          if (mode == _ConnectMode.invite || mode == _ConnectMode.deviceLink)
            field(
              _link,
              mode == _ConnectMode.invite
                  ? l10n.hubInviteLink
                  : l10n.hubDeviceLink,
              hint: 'maihub:1/…',
              lines: 3,
            ),
          if (mode != _ConnectMode.deviceLink) field(_handle, l10n.hubHandle),
          if (mode == _ConnectMode.newAccount) field(_code, l10n.hubSetupCode),
          if (mode == _ConnectMode.recover)
            field(_code, l10n.hubRecoveryKey, lines: 2),
          if (_error case final e?)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(
                e,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          FilledButton.icon(
            onPressed: _busy ? null : _connect,
            icon: _busy
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.cloud_done_outlined),
            label: Text(l10n.hubConnect),
          ),
        ],
      ),
    );
  }
}

class _ConnectedView extends StatefulWidget {
  const _ConnectedView({required this.hub});

  final HubService hub;

  @override
  State<_ConnectedView> createState() => _ConnectedViewState();
}

class _ConnectedViewState extends State<_ConnectedView> {
  String _fingerprint = '';

  @override
  void initState() {
    super.initState();
    widget.hub.fingerprint().then((f) {
      if (mounted) setState(() => _fingerprint = f);
    });
  }

  HubService get hub => widget.hub;

  Future<void> _guard(Future<void> Function() action) async {
    final l10n = context.l10n;
    try {
      await action();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(hubErrorText(l10n, e))));
      }
    }
  }

  Future<void> _createFamily() async {
    final l10n = context.l10n;
    final name = await _askText(
      context,
      l10n.hubCreateFamily,
      l10n.hubFamilyName,
    );
    if (name == null) return;
    await _guard(() => hub.createFamily(name));
  }

  Future<void> _invite() => _guard(() async {
    final link = await hub.createInvite();
    if (!mounted) return;
    await _showLink(
      context,
      title: context.l10n.hubInvite,
      text: context.l10n.hubInviteText(_fingerprint),
      link: link,
    );
  });

  Future<void> _acceptInvite() async {
    final l10n = context.l10n;
    final link = await _askText(
      context,
      l10n.hubAcceptInvite,
      l10n.hubInviteLink,
    );
    if (link == null) return;
    await _guard(() => hub.acceptInvite(link));
  }

  Future<void> _pair() => _guard(() async {
    final link = await hub.createDeviceLink();
    if (!mounted) return;
    await _showLink(
      context,
      title: context.l10n.hubPairDevice,
      text: context.l10n.hubPairText,
      link: link,
      shareable: false,
    );
  });

  Future<void> _recovery() => _guard(() async {
    final key = await hub.setupRecovery();
    if (!mounted) return;
    await _showLink(
      context,
      title: context.l10n.hubRecoverySetup,
      text: context.l10n.hubRecoveryText,
      link: key,
      qr: false,
      shareable: false,
    );
  });

  Future<void> _toggleAi(bool value) async {
    final l10n = context.l10n;
    if (value) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          icon: const Icon(Icons.auto_awesome_outlined),
          title: Text(l10n.hubAiConsentTitle),
          content: Text(l10n.hubAiConsentText),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(l10n.commonCancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(l10n.commonContinue),
            ),
          ],
        ),
      );
      if (ok != true) return;
    }
    await hub.setAiEnabled(value);
    if (value && !await hub.aiAvailable() && mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n.hubAiUnavailable)));
    }
  }

  Future<void> _disconnect() async {
    final l10n = context.l10n;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.hubDisconnect),
        content: Text(l10n.hubDisconnectText),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(l10n.commonCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(l10n.hubDisconnect),
          ),
        ],
      ),
    );
    if (ok == true) await hub.disconnect();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final acc = hub.account!;
    final family = hub.family;
    final members = (family?['members'] as List?)?.length ?? 0;
    Widget section(String title) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
      child: Text(
        title,
        style: theme.textTheme.titleMedium?.copyWith(
          fontWeight: FontWeight.w600,
        ),
      ),
    );
    final problem =
        hub.status == HubStatus.error || hub.status == HubStatus.offline;
    return ListView(
      padding: const EdgeInsets.only(bottom: 32),
      children: [
        ListTile(
          leading: Icon(
            switch (hub.status) {
              HubStatus.syncing => Icons.sync,
              HubStatus.waitingForKeys => Icons.hourglass_top,
              HubStatus.offline => Icons.cloud_off_outlined,
              HubStatus.error => Icons.error_outline,
              _ => Icons.cloud_done_outlined,
            },
            color: problem
                ? theme.colorScheme.error
                : theme.colorScheme.primary,
          ),
          title: Text(acc.server),
          subtitle: Text(hubStatusText(l10n, hub)),
          trailing: IconButton(
            tooltip: l10n.hubSyncNow,
            onPressed: hub.status == HubStatus.syncing ? null : hub.sync,
            icon: const Icon(Icons.refresh),
          ),
        ),
        section(l10n.hubAccount),
        ListTile(
          leading: const Icon(Icons.account_circle_outlined),
          title: Text(acc.handle),
          subtitle: Text('${l10n.hubFingerprint}: $_fingerprint'),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Text(
            l10n.hubFingerprintHint,
            style: theme.textTheme.bodySmall?.copyWith(color: AppColors.muted),
          ),
        ),
        ListTile(
          leading: const Icon(Icons.phonelink_outlined),
          title: Text(l10n.hubPairDevice),
          onTap: _pair,
        ),
        ListTile(
          leading: const Icon(Icons.key_outlined),
          title: Text(l10n.hubRecoverySetup),
          onTap: _recovery,
        ),
        section(l10n.hubFamily),
        if (family == null) ...[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(l10n.hubNoFamily),
          ),
          ListTile(
            leading: const Icon(Icons.diversity_3_outlined),
            title: Text(l10n.hubCreateFamily),
            onTap: _createFamily,
          ),
          ListTile(
            leading: const Icon(Icons.group_add_outlined),
            title: Text(l10n.hubAcceptInvite),
            onTap: _acceptInvite,
          ),
        ] else ...[
          ListTile(
            leading: const Icon(Icons.diversity_3_outlined),
            title: Text(hub.config?.familyName ?? l10n.hubFamily),
            subtitle: Text(l10n.hubFamilyMembers(members)),
          ),
          SwitchListTile(
            secondary: const Icon(Icons.share_outlined),
            title: Text(l10n.hubShareBudget),
            subtitle: Text(l10n.hubShareBudgetHint),
            value: hub.shareWithFamily,
            onChanged: hub.setShareWithFamily,
          ),
          if (hub.isFamilyAdmin)
            ListTile(
              leading: const Icon(Icons.qr_code_2),
              title: Text(l10n.hubInvite),
              onTap: _invite,
            ),
        ],
        section(l10n.hubAiSection),
        SwitchListTile(
          secondary: const Icon(Icons.auto_awesome_outlined),
          title: Text(l10n.hubAiSwitch),
          subtitle: Text(l10n.hubAiHint),
          value: hub.aiEnabled,
          onChanged: _toggleAi,
        ),
        if (family != null && hub.isFamilyAdmin)
          SwitchListTile(
            secondary: const Icon(Icons.admin_panel_settings_outlined),
            title: Text(l10n.hubAiFamily),
            subtitle: Text(l10n.hubAiFamilyHint),
            value: hub.familyAllowsAi,
            onChanged: (v) => _guard(() => hub.setFamilyAi(v)),
          ),
        const SizedBox(height: 16),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: OutlinedButton.icon(
            onPressed: _disconnect,
            icon: const Icon(Icons.link_off),
            label: Text(l10n.hubDisconnect),
          ),
        ),
      ],
    );
  }
}

Future<String?> _askText(BuildContext context, String title, String label) {
  final controller = TextEditingController();
  return showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: controller,
        autofocus: true,
        autocorrect: false,
        decoration: InputDecoration(labelText: label),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(context.l10n.commonCancel),
        ),
        FilledButton(
          onPressed: () {
            final v = controller.text.trim();
            Navigator.pop(context, v.isEmpty ? null : v);
          },
          child: Text(context.l10n.commonContinue),
        ),
      ],
    ),
  ).whenComplete(controller.dispose);
}

/// Link oder Schlüssel anzeigen: QR-Code, Text, Kopieren, ggf. Teilen.
Future<void> _showLink(
  BuildContext context, {
  required String title,
  required String text,
  required String link,
  bool qr = true,
  bool shareable = true,
}) {
  final l10n = context.l10n;
  return showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(text),
            const SizedBox(height: 12),
            if (qr)
              Center(
                child: SizedBox.square(
                  dimension: 220,
                  child: QrImageView(data: link, backgroundColor: Colors.white),
                ),
              ),
            const SizedBox(height: 8),
            SelectableText(
              link,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
            ),
          ],
        ),
      ),
      actions: [
        if (shareable)
          TextButton.icon(
            onPressed: () => SharePlus.instance.share(ShareParams(text: link)),
            icon: const Icon(Icons.share_outlined),
            label: Text(l10n.hubShare),
          ),
        TextButton.icon(
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: link));
            if (context.mounted) {
              ScaffoldMessenger.of(context)
                  .showSnackBar(SnackBar(content: Text(l10n.hubCopied)));
            }
          },
          icon: const Icon(Icons.copy),
          label: Text(l10n.hubCopy),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.commonUnderstood),
        ),
      ],
    ),
  );
}
