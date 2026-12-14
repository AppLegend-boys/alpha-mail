import 'package:flutter/material.dart';

import '../widgets.dart';
import 'onboarding.dart';
import 'settings.dart';

/// 내 정보: the profile from the onboarding, edited later.
class MyInfoScreen extends StatefulWidget {
  const MyInfoScreen({
    super.key,
    required this.settings,
    required this.onChanged,
  });

  final AppSettings settings;
  final ValueChanged<AppSettings> onChanged;

  @override
  State<MyInfoScreen> createState() => _MyInfoScreenState();
}

class _MyInfoScreenState extends State<MyInfoScreen> {
  late var _settings = widget.settings;

  @override
  Widget build(BuildContext context) => AppPage(
    trail: const ['설정', '내 정보'],
    children: [
      const ScreenTitle('', '내 정보'),
      const SizedBox(height: 20),
      ProfileForm(
        settings: _settings,
        section: ProfileSection.all,
        onChanged: (s) {
          setState(() => _settings = s);
          widget.onChanged(s);
        },
      ),
    ],
  );
}
