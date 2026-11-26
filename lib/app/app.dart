import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import '../core/presentation/l10n.dart';
import '../core/theme/app_theme.dart';
import 'phone_frame.dart';
import 'root_shell.dart';

class YatriApp extends StatelessWidget {
  const YatriApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      onGenerateTitle: (context) => context.l10n.appTitle,
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      // Dialogs, sheets and snack bars live inside the frame too.
      builder: (context, child) => PhoneFrame(child: child ?? const SizedBox.shrink()),
      home: const RootShell(),
    );
  }
}
