# Oyudent POS Desktop

Flutter desktop POS for Oyudent sales, invoices and loans. Sign in with an Oyudent admin account.

## Where to work

The POS handles sales, outgoing invoices, customers, loans, bank reconciliation and daily closing. Checkout and returned-order edits use stock from River Garden for Centech and Oimon for Oyudent. The cashier can search products, scan barcodes, choose lots and see low-stock warnings.

Use [Oyudent Warehouse 2](https://github.com/Uuganaa0127/Oyudent-Warehouse-2) for catalogue management, receiving and reference data. It is maintained separately.

## Sales stock and lots

**Борлуулалт** shows the Mongolian and English names, category and stock location when available. For products with several lots, select a specific stock line to see its lot, warehouse, section and shelf allocations. A printed lot on a new outgoing order is preserved in the line note for later reprints.

Search **Борлуулалт** by Mongolian or English name, barcode, lot or shelf. **Агуулахын үлдэгдэл харьцуулах** shows stock and refresh times at authorized branches. Previously viewed photos can be cached locally. Warnings flag expired stock and 30, 60 and 90 day windows. POS suggests the earliest dated, unexpired lot available for the same branch and variant. The cashier chooses the lot. Missing shelves and lots stay unknown.

**Зарлага** filters invoices by delivery status, invoice date range and payment state. The list loads product lines when you open Зарлага. Search matches product names, lots and shelf labels as well as invoice numbers and customers. The offline view uses the last saved lines for the same account, branch and invoice revision.

**Шилжүүлэг** shows incoming and outgoing branch transfers. Filter by direction and delivery status or search for a product, lot or invoice. Open a shipped transfer to check missing lots against outbound stock history. Ambiguous lots stay blank. At the sending branch, open an eligible pending or preparing transfer online and select **Засах**. Review and confirm edits, preparation, shipment or cancellation. A posted shipment is locked. The updated server issues the chosen lot and refuses the shipment when that lot is short or expired. Lines without a chosen lot, and older servers, use FIFO, so the printed lot can differ from the actual shipment. Check the movement history and verify the receiving lot physically when it is missing. If a reply was interrupted, verify the actual stock movements before enabling a retry.

When the server keeps goods in transit, the receiving branch opens a **Замд яваа** transfer online and chooses **Тоолж хүлээн авах**. The counted units enter stock once and any shortage is saved on the server for every device. With an older server, open **Хүлээн авалт шалгах** to compare physical counts and lots to the shipment. You can check saved transfers and set deadlines offline. Counts, manual deadlines, confirmations and local action history stay on this computer under the cashier's account. Remote history and names depend on what the server supplies. Use Warehouse for stock receipts.

**Орлогын падаан** and **Орлогодох** belong to Warehouse. POS reads the available stock and lot references needed for checkout. Signing in, refreshing stock and syncing sales do not download supplier invoices. Previously saved supplier invoice lists are no longer opened.

The sales screen still shows negative balances. Cashiers can add a shortage to the cart manually. Before sync, the POS checks the selected lot and holds the sale for review if the shortage grows. Barcode scans remain limited to available stock.

## Scan a QR code or barcode

Click the scanner icon in **Борлуулалт** or press **F8**. The same scanner opens in variant search, branch stock comparison, the loan product and serial fields, and social photo review. In manual Social replies, use **Scan QR / barcode** beside **Find by photo** to check a product without selecting a file. Select a confirmed match to prepare a draft. The scanner never sends a reply. Only the sales register adds a unit to the cart. Other fields use the result for lookup or to fill the chosen serial field.

- Use USB or Bluetooth scanners in **keyboard (HID) mode** with an **Enter**, **keypad Enter** or **Tab** suffix. A reader may appear to the operating system as an ordinary keyboard. In Sales, **F2** focuses the search box for direct scans. The scanner dialog also accepts typed codes. Serial port, proprietary and raw HID POS reports require a keyboard-mode adapter or driver.
- POS checks connected devices each time the scanner opens. A named reader takes priority. Otherwise POS starts the first available camera. Choose **Use camera** for video, **USB / Bluetooth** to stop video and focus the reader field, or the switch icon to cycle cameras. Refresh after plugging in a device. If access is blocked, allow POS camera access in system privacy settings. Keyboard input remains available.
- **Авто / Auto** reads QR and linear labels. For packaging with both, choose **QR** and hold the full QR inside the square. This starts the camera even if a keyboard reader is connected. QR mode ignores nearby linear barcodes and also reads Data Matrix. A 1D laser reader needs a camera or a 2D reader to scan QR codes.
- Warehouse product QR labels can contain a lot number, variant barcode or REF. POS matches exact values in the active selling branch, including leading zeros and Mongolian text. When a code identifies multiple stock lines, check the lot before selecting it. Shelf QR codes do not add items. Unmatched URLs and multi-line QR content are displayed locally.
- Two matching camera frames complete one scan. Supported formats include EAN-8/13, UPC-A/E, Code 39/128, QR and Data Matrix. Images stay in memory on this computer. No browser, file picker or AI service is needed. Scanned links are treated as text and never opened.
- POS checks the selected branch and sellable stock. A shared barcode opens the lot picker. An unknown code stays in search. An exact barcode takes priority over an equivalent UPC-A or zero-prefixed EAN-13.

## Offline sales and end-of-day sync

At sign-in, you can search and scan as soon as the branch stock and catalogue are ready. Invoice history downloads in the background. Receipt preview uses the next number from the server, including earlier reservations. On older servers the first preview waits for invoice history. To confirm you have the latest offline copy before disconnecting, wait for **Серверээс авах** to finish.

1. Sign in online. **Борлуулалт → Серверээс авах** downloads the current branch stock, product catalogue, customers and outgoing invoice lists. Visit each branch you will use before going offline. Refresh keeps the cart tied to its original warehouse and lot. A price or lot mismatch leaves the current cart intact for review.
2. For a disconnected shift, select **Офлайн ажиллах** in the profile menu. To reopen after a restart, use the fingerprint button in **Борлуулалт** while online and verify with Windows Hello. Choose **Офлайнаар нээх** at sign-in. Only use a personal Windows profile. Anyone who can verify that profile can open the selected POS data for up to 24 hours. Signing out or freshly signing in clears the register grant. The fingerprint button in **Зээл** also supports a smaller, loan-only grant.
3. Select **Баримт шалгах**. Either **Хэвлэхгүй хадгалах** or a successful **Хэвлээд хадгалах** saves the sale on this PC and reserves its quantity locally. Saving a preview PDF alone leaves the cart open. **Зарлага** shows queued receipts and the last downloaded server list. For older invoices whose server list has no line items, open the details online once to print them offline.
4. Before closing the day, sign in online as the same cashier and choose **Бүгдийг синк хийх** on the bottom bar. Review sales across branches, confirmed agreements and queued loan receipts. Clear a group to leave it on the device. **Илгээж шинэчлэх** sends the selected changes and downloads the latest server data. A product refresh or restarting the POS never submits sales.
5. Review failed items in **Зарлага** or **Зээл** before retrying. Each new sale has a stable request ID. Independent offline tills can issue the same number. Conflicts stay on the PC for review. A configured shared numbering folder still needs to be reachable over the local network. Shipping, returns, bank matching, regular invoice collection and closing use their existing online checks.

The bottom bar shows session status, pending sales, agreements and payments, and the time of the last complete sync. Select the bar to see failed items and backup locations. POS preserves recent versions of the sales queue and loan book plus a pre-sync copy. Backups are never submitted automatically. Pending records stay on the device if the cashier lacks upload permission.

In **Зээл → Гэрээ шалгах**, importing a Word agreement preserves the original DOCX under this account on this computer. Use **Эх Word хадгалах** to export those exact bytes and **Эх гэрээ хэвлэх** to open the print dialog or the default document editor. Later payments and edits leave the original unchanged. For an older import, select the same DOCX again to attach the source. Only the schedule goes to the loan tracker.

## Хяналт

The dashboard shows the day's delivered sales, receipts, outstanding balances, overdue agreements, low stock and branch totals. Unresolved payments appear separately. Branch snapshots may have different refresh times. Open **Зээл** to load contract schedules before relying on overdue totals.

Try “Өнөөдөр ямар бараа хамгийн их зарагдсан бэ?” or “GI implant аль агуулахын ямар тавиур дээр байна?” in the question field. It uses Mongolian and English keywords and downloaded records to answer stock, sales and customer questions. The seven-day stock estimate uses the past 30 days of delivered quantities by product and variant, rounded up. Review inventory before ordering. No order is placed automatically.

## Social replies

### Connect Facebook Messenger on Windows and macOS

1. Use the Facebook profile that can manage messages for both Pages. At [Meta for Developers](https://developers.facebook.com/apps/) choose **Create App**, name it **Oyudent POS**, select **Engage with customers on Messenger from Meta** and choose the appropriate business portfolio. Use one app for both Pages if the account has access to both.
2. Open **Use cases → Messenger → Customize → Messenger API settings**. Add the Oyudent and Centech Pages. Check [Page conversations permissions](https://developers.facebook.com/docs/graph-api/reference/page/conversations) for `pages_messaging`, `pages_read_engagement` and `pages_manage_metadata`. Complete any required business verification, App Review and publishing before serving public customers. Test with an app admin, developer or tester first.
3. Generate a **Page access token** for Oyudent. In the POS, select **Oyudent · Oimon → AI хариу → Facebook чат → Хуудас холбох**. Paste it into the masked field, press **Хуудас шалгах**, verify the Page name, ID and branch, then choose **Энэ салбарт холбох**. Use a separate token for **Centech · River Garden**. Keep tokens, passwords and App Secrets out of chat, screenshots and reports.
4. Repeat the link steps on each computer and POS account that needs access. After verification, the POS stores the token in Windows Credential Manager or the local macOS Keychain for that user, account and branch. To replace a key, use **Токен шинэчлэх** in the linked inbox. POS keeps the previous link until it verifies the same Page, reads its inbox and saves the new key. If secure storage is unavailable, **Зөвхөн энэ удаа ашиглах** lets you work until sign-out or exit. This temporary option leaves any saved key unchanged. Disconnect removes the current local link. Revoke compromised tokens in Meta.
5. Wait for **Мэдэгдэл асаалттай** and return to **Борлуулалт**. From a tester account, send a different test message to each Page. Check the branch shown in each top-right alert. Click an alert to open its conversation or dismiss it with ×. The small badge reopens collapsed alerts. A branch switch during a sale still requires confirmation.

While signed in, the POS checks each linked Page roughly every 20 seconds. The first successful check establishes the baseline silently. Later checks read message metadata from the 25 most recent conversations and up to five messages per conversation. Alerts can be delayed by network or rate limits, and high activity between checks can exceed that window. The POS does not receive notifications when closed. If alerts pause, check access in **Facebook чат** and refresh. These are in-app alerts and do not require a webhook.

**Facebook чат** checks the active inbox every 45 seconds while open. Choose a one-to-one conversation to view up to 30 recent messages. You can type a manual reply straight away. A new eligible text message in the selected chat starts a local draft. Review stock, variant, price and wording, edit the draft, and choose **Хянаж илгээх**. Verify the Page, recipient and final text, then choose **Зөвшөөрч илгээх** once. The POS checks for a newer message before posting. It supports text replies within 24 hours of the customer’s message. After a Page greeting or a previous reply, choose **Нэмж хариулах** to write a different follow-up within the same window. If delivery is uncertain, check Messenger directly. There is no automatic retry, bulk sending or order creation.

### Identify a customer’s product photo

Open **AI хариу → Зургийн сан ба AI** in the correct branch. With local AI enabled and Ollama running, choose an installed vision model or select **Qwen3-VL 2B татах** to request [Qwen3-VL 2B](https://ollama.com/library/qwen3-vl:2b) from Ollama on this computer. The text model used for regular messages is a separate setting. Use **Зураг бэлдэх** to index available Oyudent-hosted product photos in this branch. Run it again after catalog additions. Indexing reads catalog images over HTTPS and skips unsupported hosts, unavailable photos and redirects.

1. Open **Facebook чат** and choose **Зургаар хайх** under the customer's photo. For a saved file, use **Шинэ зурвас → Зургаар хайх**. POS accepts still JPG, PNG and WebP up to 8 MiB, 16 megapixels and 8192 pixels per side. If Meta doesn't provide a supported photo URL, refresh the conversation or use a saved photo.
2. Review up to three suggestions. The local vision model reads visible brand, product, REF, printed barcode digits, shade and size. POS also scans clear EAN-13 barcodes and compares image fingerprints against the catalog index and examples your team confirmed. These lookups and manual search work without Ollama. The suggestions are ranked hints. Similar packaging can correspond to different shades and sizes.
3. Check the exact variant. Search by name, REF or barcode if needed. If uncertain, choose **Шошгоны зураг хүсэх** to draft a request for a clearer label. This teaches nothing. **Баталж сургах** rechecks live stock and price, saves the selected variant as a local example, and prepares a draft when a reply is allowed. To fix a mistake, open the same photo and confirm the correct variant. Reviewing and sending the reply is a separate step. Photo matching never puts products in the cart.
4. A photo is downloaded only on request. The vision model gets a resized, metadata-stripped image via the local Ollama service. The POS uses a visual fingerprint, hashed label clues and hashed product/variant identifiers for example-based learning. The next search can use a confirmation immediately. Model weights stay unchanged.

### Transfer photo learning between computers

In **AI хариу → Зургийн сан ба AI**, select **Экспорт** and save the JSON file. On each target computer, sign in to the same branch and use **Импорт · Нэгтгэх**. To consolidate several computers, import each file on one PC, then export the combined set. Synchronization is manual. Staff using the same OS profile and branch share the local examples. Oyudent/Oimon and Centech/River Garden stay separate.

POS validates the version, branch and checksum, skips duplicate photos, keeps local choices on conflicts and shows a summary. Only import trusted files. The checksum checks file integrity and cannot establish who made the file. Each branch holds up to 10,000 examples. The file excludes original photos, chats, customer identities, credentials, stock, prices, the catalog index and model weights. Set up vision and build the catalog index separately on each computer. POS only suggests variants present in the current branch stock response.

### Other channels and practice

For manual Instagram or other messages, use **Шинэ зурвас → Хариу бэлдэх**. Review the draft and choose **Хариугаа нягталсан → Хариу хуулах**. Only the connected Facebook inbox can send replies.

Each real draft reads the selected branch’s current sales stock. The assistant skips expired lots and omits prices if lots disagree. Check VAT and discounts at checkout. Alternatives require matching variants, enough stock and a narrow comparison group. Staff should verify suitability. **Жишээ чат · 6** uses fictional messages and inventory separately and has no copy button.

For text messages, the local model helps classify the inquiry and choose a possible product and follow-up. POS checks the match and writes the reply using catalog facts. The model receives the inquiry text and up to 12 candidate product identities. Messenger access tokens do not enter the AI prompt. The POS keeps chats in memory while this page is open. Leaving it or switching branches clears the draft. Messages stay out of the daily reports.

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

### Windows updates

While online, choose **Шинэчлэлт шалгах** in the profile menu. Through 1.1.22, choose **Суулгагч татах**, finish any sale, close POS and open the downloaded EXE once. From 1.1.23, return to **Борлуулалт** with an empty basket, finish syncing and choose **Шинэчлэх**. POS verifies the downloaded installer's size and SHA-256 before closing. Setup reuses the installed location and reopens POS after a successful update. A failed download leaves POS running. Local data stays in `%LOCALAPPDATA%\Oyudent POS`.

To ship a Windows update, increment the three-part version and build counter in `pubspec.yaml` and push to `main`. The Windows workflow runs the tests and checks installation, startup, in-place upgrade, relaunch, and draft retention. On success the release job publishes a higher version as a stable GitHub Release. A manual workflow run only produces a test artifact. Changing just the build counter will not replace an existing release.

Keep the tag `vX.Y.Z` and the exact filename `Oyudent-POS-X.Y.Z-windows-x64.exe` for older installations. If verification fails, inspect the draft before retrying. macOS uses the separately packaged `Oyudent-POS-X.Y.Z.pkg` browser download when available.

## Loan contracts

In **Зээл → Шинэ зээл**, choose **Тэнцүү төлөлт** to split the balance evenly, or **Сарын дүнг тохируулах** to set the regular payment for a term of 2–60 months. POS subtracts the advance and puts the remaining amount in the last month. A ₮1,250,000 balance over 12 months with ₮100,000 monthly payments gives 11 payments of ₮100,000 and a final payment of ₮150,000. Check the preview before saving. Use **Хуваарь хянах → Хуваарь засах** to adjust individual dates and amounts. The installments must add up to the outstanding principal.

Use **Төлбөр → Шинэ гэрээ** to create an agreement. Select a customer and check the imported buyer details. In **Word загвар** select Oyudent or Centech, enter the lender's director in Mongolian, check the bank and account and choose **Word загвар хадгалах** to reuse the details on this PC. Review the schedule and choose **Word хадгалах**. Unconfirmed exports are marked as drafts. To export a saved agreement again, expand its entry in **Зээл**. The editable Word form includes the director's name in both the approval and signature areas. Word and PDF exports include the standard loan clauses automatically, even offline. Expand **Гэрээнд орох стандарт заалтууд** to review the wording before saving. Clauses 3.2 and 3.3 describe interest for an agreed extension and the daily late penalty. These clauses do not post charges or change balances. If you select the existing private template override, check its terms before exporting. Fill in missing bank, address and unit price information before printing. Saving a Word file does not send a payment or sync a loan.

**Зээл → Өнөөдөр төлөх** opens first with today's open installments, including partial payment balances. Check the sync time when using saved data. Use **График** to review totals and monthly payments.

With access to contracts and payments, **Зээл → Бүх гэрээ** combines the [admin tracker](https://admin.oyudent.com/loan-tracker) and this cashier’s local agreements. The first visit downloads the full contracts and payments lists. Later visits open the saved copy, including its last refresh time. **Серверийн гэрээ** and **Энэ компьютер** filter the same view. Choose **Төлөлт** for the live online payment tools.

The POS shows the tracker tabs your account can read. With permission to read only one tracker list, the first tab shows today's entries from that list. Without tracker access you can use the local ledger. The buyer shortcut opens that customer’s saved agreements.

### Import Word agreements

**Гэрээ шалгах** accepts a review JSON, tracker Excel workbooks (.xlsx) or Word agreements (.docx). Select one format per batch. JSON opens the review inbox. Word creates verified Excel schedules offline. Clean MNT agreements are stored on this PC. Repeated documents and conflicting versions are flagged. Review the results or select **Excel хадгалах** to save a combined copy. **Синк хийх** lets you select which agreements and queued receipts to send. Each new Word agreement gets its own workbook and a server duplicate check.

EUR and USD schedules stay on this PC under **Тусдаа** with their original amounts, payment cells and literal dates. They are excluded from MNT totals and sync. The Excel preview API reads only the active MNT rows. The upload copy also includes the ISO payment date on a reserved note line because this API omits the paid-date column from its preview. POS verifies the echoed date and amounts before committing.

1. Choose **Зээл → Серверийн гэрээ → Word → Excel** and select one or more `.docx` files. Use one agreement per document with a dated installment table. The limit is 100 files, 12 MB per file and 64 MB per batch. The manual flow submits each selected MNT contract separately and includes selected EUR or USD rows only in the local Excel export.
2. POS converts valid schedules automatically. **Excel бэлэн** appears after POS reads the workbook back and checks its rows. Company selection is optional. Check the borrower, agreement number, schedule and any warnings. **Excel хадгалах** saves the generated workbook even for a document already on this PC. **Ноорог хадгалах** keeps new drafts in **Энэ компьютер**. Neither action sends a file. To edit a single new agreement, choose **Ноорогт засах**.
3. **Серверт шалгах** sends the generated Excel workbook to the tracker for preview. The original Word documents stay on the PC. Numbered Word filenames that match the contract number retain the existing tracker naming convention. Check the warnings, new contracts and duplicates. **Серверт хадгалах** confirms the import once. The payment rows and any dates and notes are checked against the preview. An older server returning names only can accept a schedule with blank receipts and no notes after a warning. A mismatch or an omitted receipt blocks the import.
4. For a new contract, POS checks the saved schedule and existing company before applying the company shown in the preview. This requires permission to read both lists and link companies. Check any unresolved links in the tracker before retrying.
5. For a later payment choose **Төлөлт → Төлсөн**, check the payment date and choose **Серверт хадгалах**. For a partial payment use the edit button and enter the cumulative amount received. If a write times out, refresh the tracker before attempting it again.

**Энэ компьютер → Local AI** controls the offline loan assistant. It defaults on when the Windows Unsloth runtime and Gemma 4 E2B model are installed, and remembers your choice. The model sees approved alternative table headings or anonymous issue counts. It can suggest a due-date and amount column pair. Amounts and dates always come from the document. Verify any suggested mapping before selecting the contract. Standard tables work without the model.

### Local review and server copies

In **Зээл → Энэ компьютер → Тайлан импортлох**, select Word agreements (.docx), tracker schedules (.xlsx), PDFs with selectable text, or a POS loan review or ledger JSON file. For Word and PDF, use one agreement per document with a dated installment table and MNT amounts. Image-only scans and daily sales summaries have no readable installment schedule. You can select several files at once. Each file can be up to 12 MB.

Review the borrower, company, amounts and due dates. Matching uses the company registration number or a unique normalized name, with phone numbers helping resolve duplicate names. Conflicts stay unlinked until you choose a company. A Word-only selection opens the same Excel draft review. Other selections use **Оруулах** to add the checked loans to your local account. A contract is identified by its buyer and contract number, here and on the server. One buyer can have several numbers, and two buyers can share a number. A repeated buyer and number or document ID is blocked. A blank receipt remains unverified. An explicit zero records nonpayment.

Open **Байгууллагын үлдэгдэл** to see each company's outstanding balance, next payment and confirmed overdue amount. **Тулгах** separates past dates with missing payment evidence. Select a company to view its contracts, or use **Холбоогүй** to link remaining agreements.

Open **Зээл → Энэ компьютер** for unsent contracts. The local register is stored as JSON for your POS account across branches on this computer. **Шинэ зээл** creates a draft. Only confirmed contracts appear in the sync selection. Select **Синк хийх** to check the latest server records, send selected local changes and download updated schedules. Deselect all changes for a download only. A payment saved in the combined view is queued while you work, even when online. A changed server receipt or an uncertain save stays flagged until verified. Use the sync warning icon next to the installment to compare receipts. Accepting the server value discards only that local edit.

For offline access after restarting Windows, use the fingerprint icon while signed in and confirm with Windows Hello. Use a personal Windows account because anyone who can verify this Windows profile can open that ledger. Access lasts up to 24 hours and ends on sign-out or account change. Choose the offline option at login to open the saved loans. Internet and a fresh POS sign-in are required to sync. No password or bearer token is stored for offline access.

Open a contract to check the next due date, overdue amounts and payment dates. Choose an installment and enter the cumulative amount received and the actual date. **Төлөөгүй (0 ₮)** confirms a missed payment. **Баталгаажаагүй** means the receipt is still unknown. A missing historical date stays unknown until someone supplies it. Company links let the cashier see a buyer's loan information at checkout.

**Захиалгын зээл** lists financed orders. **Өнөөдрийн захиалга** shows order payments due today. Keep this view separate from agreement totals to avoid counting the same payment twice. Server payment edits depend on your admin permissions. See [API coverage](API-COVERAGE.md).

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
- `GET /admin/api/v1/pos/invoice-number` — reads the next serial for the business year without reserving it.
- `GET /admin/api/v1/order/list` — invoice and payment screens request the selected branch. Sign-in and manual sync use all branches to detect number conflicts and update offline copies.
- `POST /admin/api/v1/company` — creates a company from the POS billing selector.
- `POST /admin/api/v1/order/` — saves an order with company, branch, VAT mode, invoice date, note, bank account numbers, totals, and line product/variant/warehouse/price/quantity/note fields.

Checkout keeps the VAT selection and draft until the cashier saves or prints. The local queue stores the order with its original request ID. On manual sync the server should return that ID and the invoice number. If confirmation is missing, the next sync checks the request ID against the order list and detail endpoint. Open the saved order in Зарлага for A4 PDF export or use Хэвлэх / PDF for the half-sheet dispatch form.

- `GET /admin/api/v1/order/list?no_paginate=1&sort=-created_at,-id` — Zarlaga invoice list with customer, amount, and status fields.
- `POST /admin/api/v1/order/change-status` — applies the same allowed delivery-status transitions as the admin order list.
- `POST /admin/api/v1/order/:id/ship` — creates the delivery invoice for an order in preparing status.

Open a saved order to view its items. Returned orders can be edited. Download outgoing invoices in Зарлага.

## Access token

Sign in with the same username and password used at admin.oyudent.com. The app calls `POST /admin/api/v1/admin-user/login`, then `GET /admin/api/v1/admin-user/info` with the returned Bearer token, and loads company, branch, and stock data. The access token and password are kept in memory only; they are not persisted. A manual Bearer-token connection remains available from the POS header. The order APIs have not been exercised against a live account here, and no order was submitted during implementation.

If the network is unavailable the POS uses the last successful download for that account and branch. Without a valid local copy, checkout stays disabled until the connection is restored.
