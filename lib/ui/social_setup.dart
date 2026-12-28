part of '../main.dart';

class _LocalSetupDialog extends StatefulWidget {
  const _LocalSetupDialog({required this.preferred, required this.mn});
  final String? preferred;
  final bool mn;
  @override
  State<_LocalSetupDialog> createState() => _LocalSetupDialogState();
}

class _LocalSetupDialogState extends State<_LocalSetupDialog> {
  SocialSetup? _job;
  AiStage? phase;
  String? model;
  double? progress;
  bool installerOpened = false;
  String t(String mn, String en) => widget.mn ? mn : en;
  bool get running => _job != null;
  bool get ready => phase == AiStage.ready;

  @override
  void dispose() {
    _job?.close();
    super.dispose();
  }

  void _cancel() {
    _job?.close();
    _job = null;
    Navigator.pop(context);
  }

  Future<void> _run({bool useDefault = false, bool redownload = false}) async {
    if (running) return;
    if (redownload) installerOpened = false;
    late final SocialSetup job;
    _job = job = SocialSetup(
      update: (state, name, value) {
        if (!mounted || _job != job) return;
        setState(() {
          phase = state;
          if (state == AiStage.install) installerOpened = true;
          model = name;
          progress = value;
        });
      },
    );
    final verified = await job.run(
      preferred: widget.preferred,
      useDefault: useDefault,
      allowInstaller: !installerOpened,
    );
    job.close();
    if (!mounted || _job != job) return;
    setState(() {
      _job = null;
      if (verified != null) model = verified;
    });
  }

  String get _status => switch (phase) {
    null => t(
      'POS эхлээд энэ компьютерийн Ollama загварыг шалгана. Загвар байхгүй бол Qwen3 1.7B (1.4 ГБ) татна. Ollama байхгүй бол албан ёсны суулгац хөтөч дээр нээгдэнэ.',
      'POS will check for an existing local Ollama model. If needed, it will download Qwen3 1.7B (1.4 GB). If Ollama is missing, the official installer opens in your browser.',
    ),
    AiStage.check => t(
      'Дотоод загварыг шалгаж байна…',
      'Checking local models…',
    ),
    AiStage.start => t('Ollama-г асааж байна…', 'Starting Ollama…'),
    AiStage.install =>
      Platform.isMacOS
          ? t(
              'Ollama.dmg файлыг нээгээд Ollama-г Applications руу чирж оруулна уу. Ollama-г нээхэд POS автоматаар үргэлжлүүлнэ.',
              'Open Ollama.dmg, drag Ollama into Applications, then open it. POS will continue automatically.',
            )
          : t(
              'Татсан OllamaSetup.exe файлыг ажиллуулж суулгана уу. Ollama-г нээхэд POS автоматаар үргэлжлүүлнэ.',
              'Run the downloaded OllamaSetup.exe and finish installation. Open Ollama and POS will continue automatically.',
            ),
    AiStage.pull => t(
      'Qwen3 1.7B загварыг татаж байна…',
      'Downloading Qwen3 1.7B…',
    ),
    AiStage.test => t(
      'Жишээ барааны үнийн асуултаар шалгаж байна…',
      'Testing the model with a sample price question…',
    ),
    AiStage.ready => t(
      'AI бэлэн. Жишээ бараа болон үнийн асуултыг зөв танилаа.',
      'AI is ready. It identified the sample product and the price request.',
    ),
    AiStage.startFailed => t(
      'Ollama-тай холбогдсонгүй. Ollama-г нээгээд дахин шалгана уу.',
      'Ollama did not respond. Open Ollama and retry.',
    ),
    AiStage.installFailed => t(
      'Суулгац нээгдсэнгүй. ollama.com/download сайтаас суулгаад дахин шалгана уу.',
      'Could not open the installer. Install from ollama.com/download and retry.',
    ),
    AiStage.pullFailed => t(
      'Таталт дууссангүй. Интернэт, дискний зай болон Ollama-г шалгана уу.',
      'The download did not finish. Check your connection, free space and Ollama.',
    ),
    AiStage.testFailed => t(
      'Загвар жишээ асуултын шалгалтыг давсангүй. Загвараа шалгах эсвэл өөр загвар сонгоно уу.',
      'The model did not pass the sample question. Retry or select another local model.',
    ),
  };

  @override
  Widget build(BuildContext context) => AlertDialog(
    key: const ValueKey('social-setup-dialog'),
    title: Row(
      children: [
        Icon(
          ready ? Icons.check_circle_outline : Icons.memory_rounded,
          color: green,
        ),
        const SizedBox(width: 10),
        Expanded(child: Text(t('Дотоод AI тохируулах', 'Set up local AI'))),
      ],
    ),
    scrollable: true,
    content: SizedBox(
      width: 430,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (model != null) ...[
            Text(model!, style: _SocialRepliesState._title),
            const SizedBox(height: 8),
          ],
          Text(_status, style: const TextStyle(fontSize: 14, height: 1.45)),
          if (running) ...[
            const SizedBox(height: 18),
            LinearProgressIndicator(value: progress),
            if (progress != null)
              Text('${(progress! * 100).round()}%', textAlign: TextAlign.end),
          ],
          const SizedBox(height: 14),
          Text(
            t(
              'Шалгалтад зөвхөн жишээ өгөгдөл ашиглана. Чатад зурвас илгээхгүй.',
              'The check uses sample data only. No Messenger messages are sent.',
            ),
            style: _SocialRepliesState._caption,
          ),
        ],
      ),
    ),
    actions: [
      if (!ready)
        TextButton(
          key: const ValueKey('social-setup-cancel'),
          onPressed: _cancel,
          child: Text(t('Болих', 'Cancel')),
        ),
      if (!running && phase == AiStage.testFailed && model != OllamaPull.model)
        OutlinedButton(
          onPressed: () => _run(useDefault: true),
          child: Text(t('Qwen3 1.7B ашиглах', 'Use Qwen3 1.7B')),
        ),
      if (!running && installerOpened && phase == AiStage.startFailed)
        OutlinedButton(
          onPressed: () => _run(redownload: true),
          child: Text(t('Суулгац дахин татах', 'Get installer again')),
        ),
      if (!running)
        FilledButton.icon(
          key: const ValueKey('social-setup-start'),
          icon: Icon(
            ready
                ? Icons.check
                : phase == null
                ? Icons.download_rounded
                : Icons.refresh_rounded,
            size: 18,
          ),
          onPressed: ready ? () => Navigator.pop(context, model) : () => _run(),
          label: Text(
            ready
                ? t('Загварыг ашиглах', 'Use model')
                : phase == null
                ? t('Татаж ажиллуулах', 'Download and run')
                : t('Дахин шалгах', 'Retry'),
          ),
        ),
    ],
  );
}
