import 'package:flutter/material.dart';

import '../../data/app_database.dart';
import '../../data/database_provider.dart';
import '../../data/repositories/profile_repository.dart';
import '../../domain/budget.dart';
import '../../l10n/l10n.dart';
import '../../theme/app_theme.dart';
import '../../widgets/profile_avatar.dart';
import '../../widgets/snapshot_builder.dart';

String profileKindLabel(AppLocalizations l10n, ProfileKind kind) =>
    switch (kind) {
      ProfileKind.adult => l10n.profileKindAdult,
      ProfileKind.child => l10n.profileKindChild,
      ProfileKind.pet => l10n.profileKindPet,
    };

/// Einstellungen → Profile („Für wen?“), gemeinsam mit den anderen Mai-Apps.
class ProfilesPage extends StatelessWidget {
  const ProfilesPage({super.key});

  Future<void> _edit(
    BuildContext context,
    BudgetSnapshot s, [
    Profile? p,
  ]) async {
    final result = await showDialog<_ProfileDraft>(
      context: context,
      builder: (_) => _ProfileDialog(
        initial: p == null
            ? _ProfileDraft(
                '',
                s.profiles.length % AppColors.persons.length,
                ProfileKind.adult,
              )
            : _ProfileDraft(p.name, p.colorIndex, p.kind),
        isNew: p == null,
      ),
    );
    if (result == null || result.name.trim().isEmpty || !context.mounted) {
      return;
    }
    final repo = ProfileRepository(DatabaseScope.of(context));
    if (p == null) {
      final id = await repo.add(
        result.name,
        colorIndex: result.color,
        kind: result.kind,
      );
      if (s.settings.activeProfileId == null) await repo.setActive(id);
    } else {
      await repo.update(
        p.id,
        name: result.name,
        colorIndex: result.color,
        kind: result.kind,
      );
    }
  }

  Future<void> _archive(BuildContext context, Profile p) async {
    final l10n = context.l10n;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.profilesArchive),
        content: Text(l10n.profilesArchiveText),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(l10n.commonCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(l10n.commonDelete),
          ),
        ],
      ),
    );
    if (ok == true && context.mounted) {
      await ProfileRepository(DatabaseScope.of(context)).archive(p.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return SnapshotBuilder(
      builder: (context, s) => Scaffold(
        appBar: AppBar(title: Text(l10n.profilesTitle)),
        floatingActionButton: FloatingActionButton.extended(
          onPressed: () => _edit(context, s),
          icon: const Icon(Icons.person_add_alt),
          label: Text(l10n.profilesAdd),
        ),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(0, 8, 0, 96),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(
                l10n.profilesHint,
                style: const TextStyle(color: AppColors.muted),
              ),
            ),
            for (final p in s.profiles)
              ListTile(
                leading: ProfileAvatar.profile(p),
                title: Text(p.name),
                subtitle: Text(
                  [
                    if (p.id == s.settings.activeProfileId) l10n.profilesMe,
                    profileKindLabel(l10n, p.kind),
                    if (s.persons.where((x) => x.profileId == p.id).firstOrNull
                        case final person?)
                      l10n.profilesLinked(person.name),
                  ].join(' · '),
                ),
                onTap: () => _edit(context, s, p),
                trailing: PopupMenuButton<String>(
                  onSelected: (v) async {
                    final repo = ProfileRepository(DatabaseScope.of(context));
                    switch (v) {
                      case 'me':
                        await repo.setActive(p.id);
                      case 'edit':
                        await _edit(context, s, p);
                      case 'archive':
                        await _archive(context, p);
                    }
                  },
                  itemBuilder: (_) => [
                    if (p.id != s.settings.activeProfileId)
                      PopupMenuItem(
                        value: 'me',
                        child: Text(l10n.profilesSetMe),
                      ),
                    PopupMenuItem(
                      value: 'edit',
                      child: Text(l10n.profilesEdit),
                    ),
                    PopupMenuItem(
                      value: 'archive',
                      child: Text(l10n.profilesArchive),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _ProfileDraft {
  const _ProfileDraft(this.name, this.color, this.kind);
  final String name;
  final int color;
  final ProfileKind kind;
}

class _ProfileDialog extends StatefulWidget {
  const _ProfileDialog({required this.initial, required this.isNew});

  final _ProfileDraft initial;
  final bool isNew;

  @override
  State<_ProfileDialog> createState() => _ProfileDialogState();
}

class _ProfileDialogState extends State<_ProfileDialog> {
  late final _name = TextEditingController(text: widget.initial.name);
  late int _color = widget.initial.color;
  late ProfileKind _kind = widget.initial.kind;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AlertDialog(
      title: Text(widget.isNew ? l10n.profilesAdd : l10n.profilesEdit),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _name,
              autofocus: widget.isNew,
              textCapitalization: TextCapitalization.words,
              decoration: InputDecoration(labelText: l10n.profilesName),
            ),
            const SizedBox(height: 16),
            SegmentedButton<ProfileKind>(
              segments: [
                for (final k in ProfileKind.values)
                  ButtonSegment(
                    value: k,
                    label: Text(profileKindLabel(l10n, k)),
                  ),
              ],
              selected: {_kind},
              onSelectionChanged: (v) => setState(() => _kind = v.first),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (var i = 0; i < AppColors.persons.length; i++)
                  InkResponse(
                    onTap: () => setState(() => _color = i),
                    child: CircleAvatar(
                      radius: 18,
                      backgroundColor: AppColors.person(i),
                      child: i == _color
                          ? const Icon(
                              Icons.check,
                              color: Colors.white,
                              size: 18,
                            )
                          : null,
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.commonCancel),
        ),
        FilledButton(
          onPressed: () =>
              Navigator.pop(context, _ProfileDraft(_name.text, _color, _kind)),
          child: Text(l10n.commonSave),
        ),
      ],
    );
  }
}
