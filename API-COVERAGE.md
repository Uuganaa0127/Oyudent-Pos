# Oyudent POS and Warehouse API coverage

Reviewed 18 December 2026 for the desktop POS and the Warehouse app in this repository. The scope covers the Excel, loan, checkout, catalogue, receiving and delivery workflows. It does not cover unrelated admin modules. Paths below use `https://api.oyudent.com/admin/api/v1` unless another host is shown.

The cashier menu contains Борлуулалт, Зарлага and Зээл. Open Warehouse to manage Бараа, Орлого and Туслах утга. The cashier still reads the catalogue and category filters, checks stock and compares transfer receipts. The separate Oyudent-Warehouse repository has its own release cycle.

## Excel and loans

| Function | Connected routes | Behavior |
| --- | --- | --- |
| Зээл → Excel гэрээ | GET `/loan-tracker/summary`, `/loan-tracker/loans`, `/loan-tracker/loans/:id` | Search, date and status filters, summary, schedules and change history |
| Excel серверт шалгах | POST `/loan-tracker/import/preview` | Sends the selected .xlsx to the admin server for review, up to 10 MB. Shows new, existing and excluded counts, errors and warnings. |
| Серверт хадгалах | POST `/loan-tracker/import/commit` | Sends the preview token after confirmation. Existing contracts are skipped. Blanks remain unverified. Zero means confirmed unpaid. |
| Төлөлт | GET `/loan-tracker/payments`, POST `/loan-tracker/payments/mark` | Paged tracker, individual amounts and bulk status changes using row IDs and versions. Refresh after a conflict. |
| Бүх төлөлт татах | GET `/loan-tracker/payments` | All pages, independent of the visible filters. Creates an Excel snapshot of active schedules. The original review sheets and audit trail are outside this export. |
| Зээлээр борлуулах | GET `/company/ref`, POST `/order/` | Eligible buyers only. Sends isLoan, loanMonths and loanStart at checkout. |
| Захиалгын зээл and Өнөөдөр төлөх | GET `/order-loan/list`, `/order-loan/due-today`, `/order-loan/detail/:id`, `/order-loan/by-order/:orderId` | Lists and schedules for financed orders, separate from imported contracts |
| Delivered invoices in Зарлага | GET `/order/list`, `/order/detail/:id`, `/order-loan/list`, `/order-loan/by-order/:orderId` | Uses explicit payment data when present. Loan rows match by order ID. Missing or conflicting data needs review. |
| Order installments | POST `/order-loan/pay`, `/order-loan/schedule/edit` | Record a full payment or edit an unpaid schedule. No automatic payment posting. |
| Warehouse product Excel | POST `/product/excel` | Multipart file, optional images_zip, dry_run and upsert. Templates come from `admin.oyudent.com/images/product_bulk_template.xlsx` and `/images/product.zip`. |
| Орлого Excel in Warehouse and Зарлага Excel in POS | GET `/in-invoice/stock-detail/list`, `/order/detail/:id` | Local workbook generation from the saved invoice and item data. The heading uses the saved invoice total. Line amounts use unit prices and quantities. Receiving includes extra per-unit cost. |
| Transfer review | GET `/order/internal-transfer/list`, `/in-invoice/list`, `/in-invoice/stock-detail/list`, `/order/detail/:id` | Read-only. Uses exact invoice numbers to narrow the report. Check direction, date and warehouse when numbers repeat. The backend controls automatic receiving. |

## Other connections

| Function | Routes |
| --- | --- |
| Login and account permissions | POST `/admin-user/login`, GET `/admin-user/info` |
| Branches and storage | GET `/branch/ref`, `/branch/list`, `/warehouse/ref/list`, `/order/get-available-stocks` |
| Buyers | GET `/company/ref`, `/company/list`, POST `/company`, POST `https://admin.oyudent.com/api/company/check-info` |
| Catalogue | GET `/product/list`, `/product/ref`, `/product/:id`, `/product/variant/list`, `/partner/list` |
| Warehouse products, images and barcodes | POST `/product/`, `/product/image`, `/product/variant/`, `/product/variant/image`, `/product/variant/barcode/generate` |
| Warehouse reference management | GET `/ref-data/:group`, `/ref-data/ref/list`, POST `/ref-data/save/ref`, DELETE `/ref-data/delete/:id` |
| Warehouse receiving | GET `/in-invoice/list`, `/in-invoice/stock-detail/list`, POST `/in-invoice/` |
| Orders, edits, cancellation and dispatch | GET `/order/list`, `/order/detail/:id`, POST `/order/`, `/order/change-status`, `/order/:id/ship` |

## Functions without a verified dedicated Oyudent API

The reviewed admin screens did not expose a dedicated route for the following functions. Only the backend team can confirm whether additional private routes exist.

- Recording payment for an ordinary invoice. The POS register can sync confirmed receipts through a shared network folder. It checks the current order detail before each payment. The register does not post ordinary payments to admin. Legacy notes stay on the original device.
- Matching an imported agreement to a company and sharing that link or its checkout alert across devices. Local links belong to the signed-in POS account on one computer.
- Replacing existing tracker contracts on re-import, restoring the original workbook and syncing the excluded or review sheets.
- Importing agreements automatically from Drive, matching bank deposits through an admin endpoint or verifying payment from a due date. Bank statement matching runs on the POS device with manual confirmation.
- Server-side conversion of supplier workbooks. The Invoice and Items reader runs locally. Optional Kimi processing uses a separate provider. Reviewed stock entries use the receiving API.
- Cross-device cart drafts and shipment retry markers. The client also suggests invoice numbers from the order list. No atomic reservation route was verified.
- PDF layout, Excel rendering, printer control, barcode input and camera capture run on the device. The POS uses server data for lookups and reports.

## Admin functions outside the POS

The incoming stock regulatory report uses `/in-invoice/stock-report/{preview,send,history,check}` in admin. These are separate from saving an incoming invoice. Filing and status management remain in admin.

## Verification

The signed-in admin home, tracker and order-loan screens were checked. The product workbook template was downloaded and checked. The integration uses the request formats in the deployed admin client. Automated tests use simulated responses for writes, conflicts, permissions and checkout. No production import, payment, stock change or filing was used for testing. Verify account-specific permissions and writes in staging before operational rollout. If a write times out, refresh the relevant record before trying again.
