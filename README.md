# Oyudent POS Desktop

Flutter desktop POS for Oyudent sales, invoices and loans. Sign in with an Oyudent admin account.

## Where to work

The POS handles sales, outgoing invoices, customers, loans, bank reconciliation and daily closing. Checkout and returned-order edits use stock from River Garden for Centech and Oimon for Oyudent. The cashier can search products, scan barcodes, choose lots and see low-stock warnings.

Use [Oyudent Warehouse 2](https://github.com/Uuganaa0127/Oyudent-Warehouse-2) for catalogue management, receiving and reference data. It is maintained separately.

## Social replies

### Connect Facebook Messenger on Windows and macOS

1. Use the Facebook profile that can manage messages for both Pages. At [Meta for Developers](https://developers.facebook.com/apps/) choose **Create App**, name it **Oyudent POS**, select **Engage with customers on Messenger from Meta** and choose the appropriate business portfolio. Use one app for both Pages if the account has access to both.
2. Open **Use cases → Messenger → Customize → Messenger API settings**. Add the Oyudent and Centech Pages. Check [Page conversations permissions](https://developers.facebook.com/docs/graph-api/reference/page/conversations) for `pages_messaging`, `pages_read_engagement` and `pages_manage_metadata`. Complete any required business verification, App Review and publishing before serving public customers. Test with an app admin, developer or tester first.
3. Generate a **Page access token** for Oyudent. In the POS, select **Oyudent · Oimon → AI хариу → Facebook чат → Хуудас холбох**. Paste it into the masked field, press **Хуудас шалгах**, verify the Page name, ID and branch, then choose **Энэ салбарт холбох**. Use a separate token for **Centech · River Garden**. Keep tokens, passwords and App Secrets out of chat, screenshots and reports.
4. Repeat the link steps on each computer and POS account that needs access. After verification, the POS stores the token in Windows Credential Manager or the local macOS Keychain for that user, account and branch. To replace a key, use **Токен шинэчлэх** in the linked inbox. POS keeps the previous link until it verifies the same Page, reads its inbox and saves the new key. If secure storage is unavailable, **Зөвхөн энэ удаа ашиглах** lets you work until sign-out or exit. This temporary option leaves any saved key unchanged. Disconnect removes the current local link. Revoke compromised tokens in Meta.
5. Wait for **Мэдэгдэл асаалттай** and return to **Борлуулалт**. From a tester account, send a different test message to each Page. Check the branch shown in each top-right alert. Click an alert to open its conversation or dismiss it with ×. The small badge reopens collapsed alerts. A branch switch during a sale still requires confirmation.

While signed in, the POS checks each linked Page roughly every 20 seconds. The first successful check establishes the baseline silently. Later checks read message metadata from the 25 most recent conversations and up to five messages per conversation. Alerts can be delayed by network or rate limits, and high activity between checks can exceed that window. The POS does not receive notifications when closed. If alerts pause, check access in **Facebook чат** and refresh. These are in-app alerts and do not require a webhook.

**Facebook чат** checks the active inbox every 45 seconds while open. Choose a one-to-one conversation to view up to 30 recent messages. You can type a manual reply straight away. A new eligible text message in the selected chat starts a local draft. Review stock, variant, price and wording, edit the draft, and choose **Хянаж илгээх**. Verify the Page, recipient and final text, then choose **Зөвшөөрч илгээх** once. The POS checks for a newer message before posting. It supports text replies within 24 hours of the customer’s message. After a Page greeting or a previous reply, choose **Нэмж хариулах** to write a different follow-up within the same window. If delivery is uncertain, check Messenger directly. There is no automatic retry, bulk sending or order creation.

### Other channels and practice

For manual Instagram or other messages, use **Шинэ зурвас → Хариу бэлдэх**. Review the draft and choose **Хариугаа нягталсан → Хариу хуулах**. Only the connected Facebook inbox can send replies.

Each real draft reads the selected branch’s current sales stock. The assistant skips expired lots and omits prices if lots disagree. Check VAT and discounts at checkout. Alternatives require matching variants, enough stock and a narrow comparison group. Staff should verify suitability. **Жишээ чат · 6** uses fictional messages and inventory separately and has no copy button.

The local model helps classify the inquiry and choose a possible product and follow-up. POS checks the match and writes the reply using catalog facts. The model receives the inquiry text and up to 12 candidate product identities. Messenger access tokens do not enter the AI prompt. The POS keeps chats in memory while this page is open. Leaving it or switching branches clears the draft. Messages stay out of the daily reports.

- Open **AI хариу → AI татаж ажиллуулах → Татаж ажиллуулах**. POS tries an existing local Ollama installation first. On a new computer, complete the official Ollama installer and open Ollama. Leave the dialog open to continue. With no local chat model, the POS requests [Qwen3 1.7B](https://ollama.com/library/qwen3:1.7b) (about 1.4 GB) from the local Ollama service. The progress bar shows the current layer.
- The setup tests a fictional price inquiry and checks both item and intent. Choose **Загварыг ашиглах** to save the working model and enable AI. No genuine messages are used for this test. The current draft stays unchanged. Choose **Дахин бэлдэх** to replace it. Cancelling closes the POS request. A browser download that has already started must be cancelled in the browser.
- Choose an installed local Ollama chat model from **Дотоод AI**. Model requests go only to `127.0.0.1:11434`. The POS checks model metadata and rejects remote models.
- On Windows with the supported Unsloth llama.cpp runtime, choose **GGUF файл сонгох** to use a trusted local model directly. Portable builds can supply its absolute path in `data/social-model.txt` beside the app data. No model weights are distributed.
- Switch AI off to use catalog rules alone. When inference fails the screen identifies a rules-based draft. If the branch inventory cannot be read, no real draft is generated.

## Daily reports

Open **Өдрийн тайлан** in the sidebar. The signed-in POS checks for due reports every minute and saves at 18:00 Ulaanbaatar time. If the computer is off or POS is closed, the next sign-in catches up from the first enabled day for that cashier. Turning the switch off skips new scheduled days until enabled again. **Одоо хадгалах** refreshes today's file immediately. A manual save before 18:00 leaves the scheduled run in place.

On the main PC, reports stay in `%LOCALAPPDATA%\Oyudent POS\Daily reports` by default. The files include customer names, invoice numbers, item lines and financial amounts. Limit access to authorized staff. To collect files from other registers, use a dedicated Windows shared folder with restricted write access. On each sending register, use **Хуваалцсан хавтас сонгох** and confirm that destination. The POS never changes Windows sharing permissions. A disconnected register keeps a local copy and retries automatically. Changing the destination leaves older days on the original computer.

Each JSON file represents one date and register account. Amounts are hundredths of MNT. Invoice totals cover delivered sales across branches visible to that account. Pending orders, returns, transfers and unknown balances are separate. Payment receipts use the payment date. Loan balances and invoice status reflect the time of generation, including during catch-up. Multiple cashiers can see the same server invoices or share a payment register, so do not sum report files across terminals. Use branch and invoice IDs for sales and receipt IDs for collections.

## Run

```sh
flutter pub get
flutter run -d windows
```

The app can also be built for Windows or Linux from a machine with that platform's Flutter desktop build tools installed.

### Installable builds

On a Mac with Flutter and Xcode installed, run this from the project folder.

```sh
bash packaging/build-macos.sh
```

Open the resulting `.pkg` in `build/installers` to install Oyudent POS in Applications. This local build is unsigned. For public distribution, use Developer ID signing and notarization.

On a Windows x64 build PC, install Flutter, Visual Studio with **Desktop development with C++**, and Inno Setup 6. In PowerShell, run this from the project folder.

```powershell
powershell -ExecutionPolicy Bypass -File .\packaging\build-windows.ps1
```

The setup EXE in `build/installers` includes the app, Flutter assets, plugins, and the x64 Visual C++ runtime. It installs for the current user and adds a Start menu shortcut. The build tools are needed only on the build PC.

## Loan contracts

In **Зээл → Энэ компьютер → Тайлан импортлох**, select Word agreements (.docx), PDFs with selectable text, or a POS loan review or ledger JSON file. For Word and PDF, use one agreement per document with a dated installment table and MNT amounts. Image-only scans and daily sales summaries have no readable installment schedule. You can select several files at once. Each file can be up to 12 MB.

Review the borrower, company, amounts and due dates. Matching uses the company registration number or a unique normalized name, with phone numbers helping resolve duplicate names. Conflicts stay unlinked until you choose a company. Check warnings and select the agreements to add. **Оруулах** adds the checked loans to your local account and leaves existing loans and drafts intact. Repeated contract numbers and document IDs are blocked. A blank receipt remains unverified. An explicit zero records nonpayment.

Open **Байгууллагын үлдэгдэл** to see each company's outstanding balance, next payment and confirmed overdue amount. **Тулгах** separates past dates with missing payment evidence. Select a company to view its contracts, or use **Холбоогүй** to link remaining agreements.

Open **Зээл → Зээлийн гэрээ**. The local register is stored as JSON for your POS account across branches on this computer. It does not change stock. You can create a draft in **Шинэ зээл**, add products and serial numbers, then review and save the schedule. Where available, **Серверийн хуваарийг энэ компьютерт авах** loads a snapshot after review. This copy does not refresh automatically. **Серверт илгээх** sends the contracts on this computer to the server. A contract with the same name already on the server is never changed. If its schedule and receipts are equal, the local contract is linked to it. Otherwise it stays on this computer for review. Contracts marked **Серверт хадгалсан** refresh when the page opens, and their payments and company links are changed on the server.

Open a contract to check the next due date, overdue amounts and payment dates. Choose an installment and enter the cumulative amount received and the actual date. **Төлөөгүй (0 ₮)** confirms a missed payment. **Баталгаажаагүй** means the receipt is still unknown. A missing historical date stays unknown until someone supplies it. Company links let the cashier see a buyer's loan information at checkout.

**Захиалгын зээл** lists financed orders. **Өнөөдөр төлөх** shows order payments due today. Server payment edits depend on your admin permissions. See [API coverage](API-COVERAGE.md).

## Payment register and closing

In **Зарлага**, use **Төлсөн болгох** on an eligible delivered invoice. Enter the actual payment date and amount. For **Шилжүүлэг**, select a receiving account or add its number and optional bank name. Confirmed accounts are reusable in this branch. Manual bank entries are marked **Гараар · Автоматаар тулгаагүй**. Only statement-linked entries show **Хуулгатай тулгасан**. Check manual payments before applying a later statement. The register stores the full receiving account, with only the last four digits shown in payment history. With the server register, these entries also update the paid amount and balance that admin shows for the order.

Sales barcode readers can end an exact code with Enter or Tab. Choose a lot when more than one stocked line matches.

1. When the server supports it, every till uses one server register automatically and the finance views show it. No shared folder is needed. The server checks each payment, reversal and day close again, and assigns invoice numbers, so two tills cannot overpay an invoice or reuse a number. Reversals keep the original entry.
   Move earlier records once: open **Төлбөр** on each computer and account that has them and use the upload button. Repeating the upload adds nothing twice. Entries that conflict with the server are listed and stay in the file. After a till has used the server register it never returns to a file, so posting stops while the server is unreachable.
   With an older server, sign in, select the branch, then open **Төлбөр → Дундын хавтас** on every cashier account and choose the same restricted Windows network folder before posting payments.
2. On an older server without a shared folder, each cashier has a separate device-only register. Changing folders leaves existing history in the original location. Personal status notes from earlier versions are excluded from closing. Reconcile them before starting a shared register.
3. For a shared folder, use a network share supporting file locks. Grant access only to trusted staff permitted to see the register across branches. All users with write access can change the file outside the app. Keep backups of oyudent-payments-v1.jsonl. Avoid cloud sync folders, offline copies and simultaneous independent registers. When disconnected the app blocks shared writes. Check the register before retrying interrupted confirmations.
4. **Төлбөр** records cash, bank or card receipts, partial installments and confirmed unpaid status on delivered ordinary invoices. A note about a reversal is required. Loan payments still belong in the loan schedule. The register does not make bank transfers. If a server invoice changes, reconcile the existing records before proceeding.
5. For a safe practice run, open **Банк тулгах → Туршиж үзэх**. All sample payments and deliveries stay in memory. For real statements, select the branch and open **Банк тулгах → Хуулга оруулах**. Select both statements in the same picker (Ctrl-click on Windows). Each import replaces the preview. Use the first sheet of each XLSX, UTF-8 CSV or text PDF with table headers on each page, up to 12 MB per file. Use MNT. The importer reads Кредит гүйлгээ / Дебит гүйлгээ and Орлого / Зарлага with Гүйлгээний огноо and Гүйлгээний утга. Generic Date, Credit, Payer, Memo and Transaction ID also work. Use YYYY-MM-DD dates. For Amount include Type (Credit or Debit). Check skipped rows, including debits. Use XLSX for scanned or complex PDF layouts.
6. Review active and delivered invoices with an open balance in the selected branch, with or without VAT. The invoice number, company registration number and customer or contact name in the memo or payer field help rank matches. Similar transliterations, amount-only and conflicting results need review. Click **Баримттай тулгах**, verify the account, payer, time, amount and invoice, then **Баталгаажуулах**. Each payment needs confirmation. When full payment settles an unfinished order, confirm delivery separately only if the goods have been handed over. This updates delivery status on the server through the normal steps. It does not create a second dispatch. Choose **Дараа** to keep the payment and continue later from **Төлбөр → Хүргэлт дуусгах**. Check the current order status before retrying a failed delivery. **Бүртгээгүй** hides posted rows. Each credit can be applied to one invoice up to its balance. A transaction ID is unique in the register. Without an ID, the importer uses date, amount, sender and memo, plus the time and receiving IBAN when available. Use the same export format when reimporting. Older payments without time may block matching a second similar credit. Reconcile these with the original bank documents. The register saves fingerprints, amount, day and the receiving IBAN if available. Keep cashier versions consistent across tills.
7. **Харилцагч** groups delivered invoices by customer, excluding known transfers, and separates unverified totals.
8. **Өдөр хаах** compares recorded receipts with counted cash, bank and card totals for the selected branch and Ulaanbaatar business day. Enter zero explicitly for unused methods. Investigate variances, then provide a reason if there is a difference. Confirming locks that day for the branch in this register. Reconcile late bank credits before closing. Loan collections and unverified invoices are outside the register totals.

## Delivered invoice payments

Open **Зарлага → Хүргэгдсэн · Төлбөр**. Search by invoice number, buyer or registration number. The counts follow the search. Select **Төлсөн** (paid), **Төлөөгүй** (unpaid), **Хэсэгчлэн** (partially paid) or **Тулгах** (needs verification). Delivery alone does not establish payment.

For financed invoices, open **Зээлийн хуваарь** to check the order directly if the loan list has no order ID. For ordinary invoices without payment data, **Төлөв тэмдэглэх** saves a personal note on this computer. These notes appear in the counts and carry the **Энэ төхөөрөмж** label. Use the same button to clear a note. Server payment data takes precedence.

## Oyudent order APIs currently connected

The POS connection uses the API host and routes observed in the admin order-create page:

- `GET /admin/api/v1/company/ref` — company options for billing.
- `GET /admin/api/v1/branch/ref` — branch options.
- `GET /admin/api/v1/ref-data/PRODUCT_CATEGORY` — product category filters.
- `GET /admin/api/v1/product/list?no_paginate=1&sort=-created_at,-id` — full product catalog, merged with branch stock so unstocked products remain searchable and are marked unavailable.
- `GET /admin/api/v1/order/get-available-stocks?branch_id=...` — available product variants, warehouse, quantity, lot/reference, and price.
- `POST /admin/api/v1/company` — creates a company from the POS billing selector.
- `POST /admin/api/v1/order/` — saves an order with company, branch, VAT mode, invoice date, note, bank account numbers, totals, and line product/variant/warehouse/price/quantity/note fields.

Checkout keeps the VAT selection and draft until printing. A confirmed print saves the request ID with the draft before submitting the sale. The server should return that ID and the invoice number. If confirmation is missing, review the printed order before retrying. Open the saved order in Зарлага for A4 PDF export or use Хэвлэх / PDF for the half-sheet dispatch form.

- `GET /admin/api/v1/order/list?no_paginate=1&sort=-created_at,-id` — Zarlaga invoice list with customer, amount, and status fields.
- `POST /admin/api/v1/order/change-status` — applies the same allowed delivery-status transitions as the admin order list.
- `POST /admin/api/v1/order/:id/ship` — creates the delivery invoice for an order in preparing status.

Open a saved order to view its items. Returned orders can be edited. Download outgoing invoices in Зарлага.

## Access token

Sign in with the same username and password used at admin.oyudent.com. The app calls `POST /admin/api/v1/admin-user/login`, then `GET /admin/api/v1/admin-user/info` with the returned Bearer token, and loads company, branch, and stock data. The access token and password are kept in memory only; they are not persisted. A manual Bearer-token connection remains available from the POS header. The order APIs have not been exercised against a live account here, and no order was submitted during implementation.

If branch stock cannot be loaded, the cashier shows an empty catalogue and disables checkout until the connection is restored.
