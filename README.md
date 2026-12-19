# Oyudent POS Desktop

Flutter desktop POS for Oyudent sales, invoices and loans. Sign in with an Oyudent admin account.

## Where to work

The cashier menu contains **Борлуулалт**, **Зарлага** and **Зээл**. Use [Warehouse](warehouse/README.md) for **Бараа** (products and variants), **Орлого** (receiving) and **Туслах утга** (reference data). Both apps use the same Oyudent API. Cashiers still have product search, barcode entry, branch stock, low-stock warnings and read-only transfer review.

## Run

```sh
flutter pub get
flutter run -d macos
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

## Shared Excel tracker

Sign in and select **Зээл → Excel гэрээ → Excel серверт шалгах**. Choosing a workbook sends it to the Oyudent server for preview. Review warnings and duplicates, then choose **Серверт хадгалах** to save new agreements. Use **Төлөлт** to update payment records and **Бүх төлөлт татах** for a full export. These actions depend on your admin account permissions.

**Захиалгын зээл** lists financed sales. **Өнөөдөр төлөх** shows the same order payments due today as the admin home page. Each eligible customer has a **Зээлээр борлуулах** option in checkout.

See [API coverage](API-COVERAGE.md) for connections, local features and verification limits.

## Local Excel tracker

1. Sign in and select **Зээл → Энэ компьютер → Excel оруулах**. Choose an Oyudent loan tracker (.xlsx) with row 7 headers on **Төлөлт**. The POS reads the dates and amounts directly. The **Тусдаа** sheet stays outside the totals.
2. Check the preview. Expand **Нэр таарсан байгууллага** and select only verified company matches. Confirm with **Оруулах**. For other clients expand the loan and choose **Байгууллагатай холбох**. Search by name or registration number.
3. Choose a linked buyer at checkout to see the next due amount. Open the loan to edit an installment. Enter cumulative money received, zero for confirmed nonpayment, or leave blank for an unverified payment. Scheduled remaining includes today and later dates before receipts. Unverified past installments are excluded from confirmed arrears.
4. Use **Excel татах** for a new copy. Re-import replaces the current list after confirmation. Identical schedules retain company links and fill empty payment cells from local records. For conflicting receipts the incoming number wins after confirmation. Export before replacing changed or removed schedules.

The **Энэ компьютер** tab stores this register locally as JSON under the POS account, across branches on the same computer. It does not transmit the tracker to the order API, change stock, or sync to other devices. Company links stay on the device. Protect access to the operating system account and saved workbooks.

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

Open a saved order to view its items. Returned orders can be edited. Download outgoing invoices in Зарлага. The Warehouse app included in this repository provides incoming invoice downloads in Орлого.

## Access token

Sign in with the same username and password used at admin.oyudent.com. The app calls `POST /admin/api/v1/admin-user/login`, then `GET /admin/api/v1/admin-user/info` with the returned Bearer token, and loads company, branch, and stock data. The access token and password are kept in memory only; they are not persisted. A manual Bearer-token connection remains available from the POS header. The order APIs have not been exercised against a live account here, and no order was submitted during implementation.

If branch stock cannot be loaded, the cashier shows an empty catalogue and disables checkout until the connection is restored. The Warehouse bulk product importer requires a token. The provided workbook uses `Products` and `Variants` sheets; `product_bulk_template.xlsx` is an example template.
