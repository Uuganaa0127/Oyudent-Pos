part of '../main.dart';

class OyudentPosApp extends StatelessWidget {
  const OyudentPosApp({super.key});

  static const _uiFont = 'Segoe UI';
  static const _buttonText = TextStyle(
    fontFamily: _uiFont,
    fontSize: 14,
    fontWeight: FontWeight.w600,
  );
  static const _shape = RoundedRectangleBorder(
    borderRadius: BorderRadius.all(Radius.circular(10)),
  );

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Oyudent POS',
    locale: const Locale('mn'),
    supportedLocales: const [Locale('mn')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      useMaterial3: true,
      brightness: Brightness.light,
      fontFamily: _uiFont,
      fontFamilyFallback: const ['Inter', 'Arial'],
      hoverColor: const Color(0x0D1B60CF),
      focusColor: const Color(0x201B60CF),
      splashFactory: InkRipple.splashFactory,
      textSelectionTheme: const TextSelectionThemeData(
        cursorColor: aquaGlow,
        selectionColor: Color(0x443D8AF5),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: panelColor,
        surfaceTintColor: Colors.transparent,
        shadowColor: const Color(0x50132647),
        elevation: 8,
        position: PopupMenuPosition.under,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: lineColor),
        ),
        menuPadding: const EdgeInsets.all(5),
        textStyle: const TextStyle(
          fontSize: 14,
          color: ink,
          fontWeight: FontWeight.w500,
        ),
      ),
      snackBarTheme: const SnackBarThemeData(
        backgroundColor: _rail,
        actionTextColor: _mint,
        contentTextStyle: TextStyle(
          fontFamily: _uiFont,
          fontSize: 14,
          color: Colors.white,
        ),
        behavior: SnackBarBehavior.floating,
        shape: _shape,
        elevation: 4,
      ),
      datePickerTheme: DatePickerThemeData(
        backgroundColor: panelColor,
        surfaceTintColor: Colors.transparent,
        rangePickerBackgroundColor: panelColor,
        rangeSelectionBackgroundColor: activeSurface,
        rangePickerHeaderBackgroundColor: inputSurface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: green,
          textStyle: _buttonText,
          shape: _shape,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: SegmentedButton.styleFrom(
          backgroundColor: panelColor,
          foregroundColor: muted,
          selectedForegroundColor: green,
          selectedBackgroundColor: activeSurface,
          textStyle: _buttonText,
          shape: _shape,
          side: const BorderSide(color: lineColor),
        ),
      ),
      scrollbarTheme: ScrollbarThemeData(
        radius: const Radius.circular(8),
        thickness: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.hovered) ? 9 : 6,
        ),
        thumbColor: WidgetStateProperty.resolveWith(
          (s) =>
              s.contains(WidgetState.hovered) || s.contains(WidgetState.dragged)
              ? const Color(0xAD7086A0)
              : const Color(0x606D839E),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: panelColor,
        selectedColor: activeSurface,
        checkmarkColor: green,
        showCheckmark: false,
        labelStyle: const TextStyle(
          fontFamily: _uiFont,
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: ink,
        ),
        side: WidgetStateBorderSide.resolveWith(
          (s) => BorderSide(
            color: s.contains(WidgetState.selected)
                ? const Color(0xFFA8C6F6)
                : lineColor,
          ),
        ),
        shape: _shape,
      ),
      dataTableTheme: const DataTableThemeData(
        headingRowColor: WidgetStatePropertyAll(deepSpaceMid),
        headingTextStyle: TextStyle(
          color: aquaGlow,
          fontWeight: FontWeight.w600,
        ),
      ),

      scaffoldBackgroundColor: canvas,
      colorScheme:
          ColorScheme.fromSeed(
            seedColor: green,
            brightness: Brightness.light,
            surface: panelColor,
          ).copyWith(
            primary: green,
            onPrimary: deepSpace,
            secondary: aquaGlow,
            tertiary: violet,
            error: errorInk,
            onSurface: ink,
            onSurfaceVariant: muted,
            outline: lineColor,
            outlineVariant: lineColor,
            secondaryContainer: activeSurface,
            onSecondaryContainer: green,
            primaryContainer: activeSurface,
            onPrimaryContainer: green,
          ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: green,
          foregroundColor: deepSpace,
          minimumSize: const Size(44, 42),
          textStyle: _buttonText,
          shape: _shape,
          padding: const EdgeInsets.symmetric(horizontal: 17, vertical: 11),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: green,
          minimumSize: const Size(44, 42),
          side: const BorderSide(color: lineColor),
          shape: _shape,
          padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 11),
          textStyle: _buttonText,
        ),
      ),
      dialogTheme: DialogThemeData(
        elevation: 18,
        shadowColor: const Color(0x60102146),
        titleTextStyle: const TextStyle(
          fontFamily: _uiFont,
          fontWeight: FontWeight.w700,
          fontSize: 20,
          color: ink,
        ),
        contentTextStyle: const TextStyle(
          fontFamily: _uiFont,
          fontSize: 14,
          color: ink,
        ),
        backgroundColor: panelColor,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: const BorderSide(color: lineColor),
        ),
      ),
      dividerTheme: const DividerThemeData(color: lineColor, thickness: 1),
      tooltipTheme: TooltipThemeData(
        textStyle: const TextStyle(
          fontFamily: _uiFont,
          color: Colors.white,
          fontSize: 13,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        waitDuration: const Duration(milliseconds: 400),
        decoration: BoxDecoration(
          color: _rail,
          borderRadius: BorderRadius.circular(8),
        ),
      ),

      appBarTheme: const AppBarTheme(
        backgroundColor: panelColor,
        foregroundColor: ink,
        surfaceTintColor: Colors.transparent,
        centerTitle: false,
        titleTextStyle: TextStyle(
          fontSize: 21,
          fontWeight: FontWeight.w700,
          color: ink,
        ),
      ),
      progressIndicatorTheme: const ProgressIndicatorThemeData(
        color: green,
        linearTrackColor: lineColor,
        linearMinHeight: 5,
      ),
      visualDensity: VisualDensity.standard,
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: panelColor,
        hintStyle: const TextStyle(color: muted, fontSize: 14),
        labelStyle: const TextStyle(color: muted, fontSize: 14),
        prefixIconColor: WidgetStateColor.resolveWith(
          (s) => s.contains(WidgetState.focused) ? green : muted,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: lineColor),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: lineColor),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: aquaGlow, width: 1.6),
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 13,
        ),
      ),
      cardTheme: CardThemeData(
        color: panelColor,
        elevation: 0,
        shadowColor: const Color(0x160A1424),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: const BorderSide(color: lineColor),
        ),
        margin: const EdgeInsets.symmetric(vertical: 6),
      ),
    ),
    home: const LoginPage(),
  );
}
