/// Native app menu bar entries shared by the macOS menu bar.
///
/// `PlatformMenuBar` is only rendered by Flutter on macOS. Windows and Linux
/// use the tray's context menu for the same show/hide/exit actions.
library;

import 'package:flutter/widgets.dart';

List<PlatformMenu> buildAppMenus({
  required VoidCallback onShowWindow,
  required VoidCallback onHideWindow,
  required VoidCallback onExit,
}) {
  return <PlatformMenu>[
    PlatformMenu(
      label: 'پنجره',
      menus: <PlatformMenuItem>[
        PlatformMenuItem(
          label: 'نمایش پنجره',
          onSelected: onShowWindow,
        ),
        PlatformMenuItem(
          label: 'پنهان کردن پنجره',
          onSelected: onHideWindow,
        ),
        PlatformMenuItem(
          label: 'خروج از برنامه',
          onSelected: onExit,
        ),
      ],
    ),
  ];
}

PlatformMenuBar buildAppMenuBar({
  required Widget child,
  required VoidCallback onShowWindow,
  required VoidCallback onHideWindow,
  required VoidCallback onExit,
}) {
  return PlatformMenuBar(
    menus: buildAppMenus(
      onShowWindow: onShowWindow,
      onHideWindow: onHideWindow,
      onExit: onExit,
    ),
    child: child,
  );
}
