# Oyudent POS API coverage

The Windows cashier uses `https://api.oyudent.com/admin/api/v1` unless another host is shown.

The POS reads product categories, branch stock, variants and lots for sales. It excludes internal transfers from customer collections. Only Warehouse handles catalogue editing and receiving. POS keeps the lot reference supplied with stock for checkout and reconciliation. When checking a specific transfer, POS can read the linked stock movements and matching transfer receipt. It does not edit or create supplier invoices.

## Loans and reports

| Function | Connected routes | Behavior |
| --- | --- | --- |
| Зээл → Өнөөдөр төлөх | GET `/loan-tracker/loans`, `/loan-tracker/payments` | Uses open installments in the combined schedule. Accounts with only one read permission use that endpoint, with date filters and partial payment checks. |
| Зээл → Бүх гэрээ | GET `/loan-tracker/loans`, `/loan-tracker/payments` | Full paginated snapshots are cached by POS account. Initial download and manual sync require both read permissions. Offline restart is an optional Windows Hello feature. |
| Гэрээ шалгах, Синк хийх, Word → Excel | POST `/loan-tracker/import/preview`, `/loan-tracker/import/commit` | Гэрээ шалгах saves locally. Manual sync sends one verified MNT workbook per agreement, checks live duplicates, commits only the preview token and verifies the resulting record. Word → Excel also permits a manual preview and confirmation. EUR and USD stay local. |
| Төлөлт | GET `/loan-tracker/payments`, POST `/loan-tracker/payments/mark` | Paged tracker, individual amounts and bulk status changes using row IDs and versions. Local edits queue until manual sync. Original ID, version and receipt must match before posting. An ambiguous response requires verification before another write. |
| Loan charts and local copy | GET `/loan-tracker/payments` | Reads all pages of active schedules, including known receipt dates. |
| Зээл → Синк хийх | POST `/loan-tracker/contracts`, `/loan-tracker/loans/:id/company` | The server matches buyer and contract number, returns the existing ID for a repeat and a reason when the content differs. Reviewed Word agreements use Excel when import permissions are available. Other contracts use JSON. Linking selected companies is a separate authorized operation. |
| Төлбөр, Өдөр хаах | GET `/pos/register`, POST `/pos/payments`, `/pos/payments/reverse`, `/pos/day-close`, `/pos/register/import` | Server payment register shared by all tills. A 404 keeps the file register. |
| Падааны дугаар | GET `/pos/invoice-number`, GET `/order/list` | Download seeds the receipt counter. Offline checkout uses the local and configured shared counters. Manual sync blocks duplicate numbers. |
| Борлуулалт → Серверээс авах | GET `/product/list`, `/branch/ref`, `/company/ref`, `/ref-data/PRODUCT_CATEGORY`, `/order/get-available-stocks`, `/order/list` | Refreshes local reference data without sending transactions. |
| Бүгдийг синк хийх | GET `/order/list`, `/order/detail/:id`, `/order/get-available-stocks`, POST `/order/`, loan tracker endpoints | Confirms selected queued sales by request ID and refreshes orders, inventory and loan schedules. |
| Өдрийн тайлан | GET `/pos/daily-report` | Server totals for the branch and day. |
| Зээлээр борлуулах | GET `/company/ref`, POST `/order/` | Eligible buyers only. Saves isLoan, loanMonths and loanStart locally at checkout and sends them on sync. |
| Захиалгын зээл and Өнөөдрийн захиалга | GET `/order-loan/list`, `/order-loan/due-today`, `/order-loan/detail/:id`, `/order-loan/by-order/:orderId` | Lists and schedules for financed orders, separate from imported contracts. On the due-today endpoint a successful response with a null data field means the server returned an empty list. |
| Шилжүүлэг | GET `/order/list`, `/order/internal-transfer/list`, `/order/detail/:id`, `/in-invoice/stock-txn/list`, `/in-invoice/stock-detail/list`, `/in-invoice/list` | Compares outgoing movement and original transfer posting. Physical counts and manual deadlines stay on this PC. |
| Шилжүүлэг → Тоолж хүлээн авах | POST `/order/:id/receive` | Receiving branch only, online, for transfers in transit. Sends the counted quantity of each issued lot with a request ID. A repeat never adds stock twice. |
| Шилжүүлэг → Засах | POST `/order/`, `/order/change-status`, `/order/:id/ship` | Sending branch only. Changes require confirmation and a fresh order check. The updated server ships the chosen lot and answers 409 without moving stock when it is short, expired or changed. Older servers ship FIFO and may omit the destination lot. |
| Хяналт and Зарлага | GET `/order/list`, `/order/item/list`, `/pos/register`, `/order-loan/list` | Uses scoped invoice and payment snapshots. The branch comparison also uses `/order/get-available-stocks`. |
| Delivered invoices in Зарлага | GET `/order/list`, `/order/detail/:id`, `/order-loan/list`, `/order-loan/by-order/:orderId` | Uses `paid_amount`, `balance` and `payment_status` when present. `REVIEW` means a receipt was made against another total. Loan rows match by order ID. Missing or conflicting data needs review. |
| Order installments | POST `/order-loan/pay`, `/order-loan/schedule/edit` | Record a full or partial payment up to the remaining amount, with a request ID so a repeat is recorded once. Edit an unpaid schedule. A server without partial payments answers with its reason. No automatic payment posting. |
| Зарлага → Сөрөг зарлага | POST `/order/:id/ship/negative` | Sales only, for staff the server marks as allowed. Requires a reason. |
| Зарлага Excel | GET `/order/detail/:id` | Creates a workbook locally from the order total, item quantities, unit prices, lots and VAT. |
| Зарлага → Төлсөн болгох | GET `/order/detail/:id` | Rechecks delivery, identity and amount. Payments including date and receiving account are recorded in the server register, or on an older server in the local or shared POS register. The backend still controls automatic receiving. |
| Банк тулгах | GET `/order/list`, `/order/detail/:id`, POST `/order/change-status` | Every credit requires review. The POS records payment in the server register, or on an older server in the local or shared register. A separate confirmation can advance a fully paid order to delivered. The demo uses in-memory data only. |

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

- On a server without `/pos/register`: recording payment for an ordinary invoice. The POS register can sync confirmed receipts through a shared network folder. It checks the current order detail before each payment. The register does not post ordinary payments to admin. Legacy notes stay on the original device.
- Sharing a local draft or its checkout alert across devices. Server contract links use the tracker company endpoint after verification.
- Importing agreements automatically from Drive, matching bank deposits through an admin endpoint or verifying payment from a due date. Bank statement matching runs on the POS device with manual confirmation.
- Cross-device cart drafts and shipment retry markers.
- PDF layout, Excel rendering, printer control and barcode input run on the device. The POS uses server data for lookups and reports.

## Verification

The signed-in admin home, tracker and order-loan screens were checked. The integration uses the request formats in the deployed admin client. Automated tests use simulated responses for writes, conflicts, permissions and checkout. Tests use sample data and do not submit live transactions. Verify account-specific permissions and writes in staging before operational rollout. If a write times out, refresh the relevant record before trying again.
