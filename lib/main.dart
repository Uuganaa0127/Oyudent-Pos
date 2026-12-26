import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter/material.dart';

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'dart:async' show TimeoutException, Timer;

import 'package:flutter/services.dart'
    show rootBundle, MethodChannel, KeyDownEvent, LogicalKeyboardKey;
import 'package:flutter/foundation.dart' show compute, kIsWeb;

import 'package:pdf/pdf.dart' show PdfPageFormat;

import 'services/order_pdf.dart';
import 'services/invoice_excel.dart';
import 'services/invoice_report.dart';
import 'services/invoice_sequence.dart';
import 'services/offline_converter.dart';
import 'services/invoice_payment.dart';
import 'services/payment_register.dart';
import 'services/bank_match.dart';
import 'services/statement_pdf_stub.dart'
    if (dart.library.io) 'services/statement_pdf.dart';
import 'services/loans.dart';
import 'services/loan_review.dart';
import 'services/loan_overview.dart';
import 'services/local_loan_ai.dart';
import 'services/sales_warehouse.dart';
import 'services/loan_api.dart';
import 'services/camera_scan_stub.dart'
    if (dart.library.js_interop) 'services/camera_scan_web.dart';

import 'package:file_picker/file_picker.dart';
import 'package:http/http.dart' as http;

import 'services/oyudent_api.dart';
import 'services/receiving_variants.dart';
import 'services/kimi_pi.dart';
import 'services/timed_http.dart';
part 'ui/pi_review.dart';
part 'ui/pi_import_panel.dart';
part 'ui/warehouse_search.dart';
part 'ui/warehouse_home.dart';

part 'ui/app_theme.dart';
part 'ui/design_tokens.dart';
part 'ui/identity.dart';
part 'ui/reference_page.dart';
part 'ui/login_page.dart';
part 'ui/pos_shell.dart';
part 'ui/register.dart';
part 'ui/loan_page.dart';
part 'ui/loan_dashboard.dart';
part 'ui/loan_ai_check.dart';
part 'ui/loan_draft.dart';
part 'ui/loan_documents.dart';
part 'ui/loan_paper.dart';
part 'ui/admin_loans.dart';
part 'ui/receipt_print.dart';
part 'ui/dispatch_fields.dart';
part 'ui/receive_picker.dart';
part 'ui/app_update.dart';
part 'ui/local_sales.dart';
part 'ui/transfer_review.dart';
part 'ui/invoice_pages.dart';
part 'ui/invoice_payments.dart';
part 'ui/payment_workspace.dart';
part 'ui/bank_demo.dart';
part 'ui/bank_delivery.dart';
part 'ui/collect_payment.dart';
part 'ui/invoice_download.dart';
part 'ui/order_details.dart';
part 'ui/product_pages.dart';
part 'ui/incoming_invoice_page.dart';
part 'ui/incoming_stock.dart';
part 'ui/shipment_pricing.dart';
part 'ui/dialogs.dart';
part 'ui/shared_widgets.dart';
part 'models/product.dart';
part 'ui/product_widgets.dart';

void main() => runApp(const OyudentPosApp());
