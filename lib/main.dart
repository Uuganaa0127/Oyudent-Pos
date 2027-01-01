import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter/material.dart';

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'dart:async' show Timer, TimeoutException, unawaited;

import 'package:flutter/services.dart'
    show
        rootBundle,
        MethodChannel,
        PlatformException,
        KeyEvent,
        HardwareKeyboard,
        KeyDownEvent,
        LogicalKeyboardKey,
        Clipboard,
        ClipboardData;
import 'package:flutter/foundation.dart' show compute;

import 'package:pdf/pdf.dart' show PdfPageFormat;

import 'services/order_pdf.dart';
import 'services/invoice_report.dart';
import 'services/invoice_sequence.dart';
import 'services/invoice_cache.dart';
import 'services/sale_queue.dart';
import 'services/pos_backup.dart';
import 'services/pos_update.dart';
import 'services/sales_insights.dart';
import 'services/scan_camera.dart';
import 'services/invoice_payment.dart';
import 'services/payment_register.dart';
import 'services/server_register.dart';
import 'services/daily_agent.dart';
import 'services/bank_match.dart';
import 'services/statement_pdf_stub.dart'
    if (dart.library.io) 'services/statement_pdf.dart';
import 'services/loans.dart';
import 'services/loan_review.dart';
import 'services/loan_company_match.dart';
import 'services/loan_import.dart';
import 'services/loan_original.dart';
import 'services/loan_docx.dart';
import 'services/loan_standard_clauses.dart';
import 'services/loan_terms.dart';
import 'services/loan_word_export.dart';
import 'services/loan_transfer.dart';
import 'services/loan_snapshot.dart';
import 'services/loan_offline.dart';
import 'services/loan_push.dart';
import 'services/loan_unlock.dart';
import 'services/loan_pdf_stub.dart'
    if (dart.library.io) 'services/loan_pdf.dart';
import 'services/loan_overview.dart';
import 'services/local_loan_ai.dart';
import 'services/social_ai.dart';
import 'services/product_image.dart';
import 'services/social_photos.dart';
import 'services/photo_memory.dart';
import 'services/photo_catalog.dart';
import 'services/ollama_pull.dart';
import 'services/social_setup.dart';
import 'services/social_catalog.dart';
import 'services/social_examples.dart';
import 'services/social_gguf.dart';
import 'services/messenger_api.dart';
import 'services/messenger_alerts.dart';
import 'services/messenger_send.dart';
import 'services/messenger_vault.dart';
import 'services/messenger_session.dart';
import 'services/sales_warehouse.dart';
import 'services/loan_api.dart';

import 'package:file_picker/file_picker.dart';
import 'package:http/http.dart' as http;

import 'services/oyudent_api.dart';
part 'ui/sale_stock_picker.dart';
part 'ui/warehouse_compare.dart';
part 'ui/stock_insights.dart';

part 'ui/app_theme.dart';
part 'ui/barcode_scanner.dart';
part 'ui/design_tokens.dart';
part 'ui/desktop_select.dart';
part 'ui/identity.dart';
part 'ui/login_page.dart';
part 'ui/pos_shell.dart';
part 'ui/social_replies.dart';
part 'ui/social_photos.dart';
part 'ui/photo_settings.dart';
part 'ui/social_setup.dart';
part 'ui/social_stock.dart';
part 'ui/messenger_inbox.dart';
part 'ui/messenger_alerts.dart';
part 'ui/messenger_setup.dart';
part 'ui/register.dart';
part 'ui/customer_accounts.dart';
part 'ui/sale_categories.dart';
part 'ui/daily_agent.dart';
part 'ui/loan_page.dart';
part 'ui/loan_companies.dart';
part 'ui/loan_import.dart';
part 'ui/loan_transfer.dart';
part 'ui/loan_check.dart';
part 'ui/loan_sync.dart';
part 'ui/loan_unlock.dart';
part 'ui/loan_server.dart';
part 'ui/loan_dashboard.dart';
part 'ui/loan_ai_check.dart';
part 'ui/loan_draft.dart';
part 'ui/loan_documents.dart';
part 'ui/loan_paper.dart';
part 'ui/loan_word.dart';
part 'ui/loan_original.dart';
part 'ui/admin_loans.dart';
part 'ui/receipt_print.dart';
part 'ui/dispatch_fields.dart';
part 'ui/app_update.dart';
part 'ui/local_sales.dart';
part 'ui/sale_cache.dart';
part 'ui/pos_sync.dart';
part 'ui/sync_status.dart';
part 'ui/insights_source.dart';
part 'ui/insights_page.dart';
part 'ui/offline_register.dart';
part 'ui/transfer_review.dart';
part 'ui/transfer_actions.dart';
part 'ui/transfer_create.dart';
part 'ui/transfer_history.dart';
part 'ui/branch_transfers.dart';
part 'ui/issued_lots.dart';
part 'ui/invoice_pages.dart';
part 'ui/invoice_filters.dart';
part 'ui/outgoing_products.dart';
part 'ui/invoice_payments.dart';
part 'ui/payment_workspace.dart';
part 'ui/server_register.dart';
part 'ui/bank_demo.dart';
part 'ui/bank_delivery.dart';
part 'ui/collect_payment.dart';
part 'ui/invoice_download.dart';
part 'ui/order_details.dart';
part 'ui/shared_widgets.dart';
part 'models/product.dart';
part 'ui/product_widgets.dart';

void main() => runApp(const OyudentPosApp());
