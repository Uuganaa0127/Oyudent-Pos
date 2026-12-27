# Oyudent POS API coverage

The Windows cashier uses `https://api.oyudent.com/admin/api/v1` unless another host is shown.

The POS reads product categories, branch stock, variants and lots for sales. It excludes internal transfers from customer collections. Catalogue editing and receiving are handled separately.

## Loans and reports

| Function | Connected routes | Behavior |
| --- | --- | --- |
| Зээл → Зээлийн гэрээ | GET `/loan-tracker/summary`, `/loan-tracker/loans`, `/loan-tracker/loans/:id` | Search, date and status filters, summary, schedules and change history |
| Төлөлт | GET `/loan-tracker/payments`, POST `/loan-tracker/payments/mark` | Paged tracker, individual amounts and bulk status changes using row IDs and versions. Refresh after a conflict. |
| Loan charts and local copy | GET `/loan-tracker/payments` | Reads all pages of active schedules, including known receipt dates. |
| Зээлээр борлуулах | GET `/company/ref`, POST `/order/` | Eligible buyers only. Sends isLoan, loanMonths and loanStart at checkout. |
| Захиалгын зээл and Өнөөдөр төлөх | GET `/order-loan/list`, `/order-loan/due-today`, `/order-loan/detail/:id`, `/order-loan/by-order/:orderId` | Lists and schedules for financed orders, separate from imported contracts |
| Delivered invoices in Зарлага | GET `/order/list`, `/order/detail/:id`, `/order-loan/list`, `/order-loan/by-order/:orderId` | Uses explicit payment data when present. Loan rows match by order ID. Missing or conflicting data needs review. |
| Order installments | POST `/order-loan/pay`, `/order-loan/schedule/edit` | Record a full payment or edit an unpaid schedule. No automatic payment posting. |
| Зарлага Excel | GET `/order/detail/:id` | Creates a workbook locally from the order total, item quantities, unit prices, lots and VAT. |
| Зарлага → Төлсөн болгох | GET `/order/detail/:id` | Rechecks delivery, identity and amount. Payments including date and receiving account are recorded only in the local or shared POS register. The backend still controls automatic receiving. |
| Банк тулгах | GET `/order/list`, `/order/detail/:id`, POST `/order/change-status` | Every credit requires review. The POS records payment in the local or shared register. A separate confirmation can advance a fully paid order to delivered. The demo uses in-memory data only. |

## Other connections

| Function | Routes |
| --- | --- |
| Login and account permissions | POST `/admin-user/login`, GET `/admin-user/info` |
| Branches and storage | GET `/branch/ref`, `/warehouse/ref/list`, `/order/get-available-stocks` |
| Buyers | GET `/company/ref`, `/company/list`, POST `/company`, POST `https://admin.oyudent.com/api/company/check-info` |
| Sales catalogue | GET `/product/list`, `/ref-data/PRODUCT_CATEGORY` |
| Orders, edits, cancellation and dispatch | GET `/order/list`, `/order/detail/:id`, POST `/order/`, `/order/change-status`, `/order/:id/ship` |

## Functions without a verified dedicated Oyudent API

The reviewed admin screens did not expose a dedicated route for the following functions. Only the backend team can confirm whether additional private routes exist.

- Recording payment for an ordinary invoice. The POS register can sync confirmed receipts through a shared network folder. It checks the current order detail before each payment. The register does not post ordinary payments to admin. Legacy notes stay on the original device.
- Matching an imported agreement to a company and sharing that link or its checkout alert across devices. Local links belong to the signed-in POS account on one computer.
- Importing agreements automatically from Drive, matching bank deposits through an admin endpoint or verifying payment from a due date. Bank statement matching runs on the POS device with manual confirmation.
- Cross-device cart drafts and shipment retry markers. The client also suggests invoice numbers from the order list. No atomic reservation route was verified.
- PDF layout, Excel rendering, printer control and barcode input run on the device. The POS uses server data for lookups and reports.

## Verification

The signed-in admin home, tracker and order-loan screens were checked. The integration uses the request formats in the deployed admin client. Automated tests use simulated responses for writes, conflicts, permissions and checkout. Tests use sample data and do not submit live transactions. Verify account-specific permissions and writes in staging before operational rollout. If a write times out, refresh the relevant record before trying again.
