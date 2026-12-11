# Oyudent Warehouse

A separate browser app for Бараа, Орлого, and Туслах утга. Sign in with an existing Oyudent admin account. Both phone and desktop use the same API and branch stock as the POS. An internet connection is required.

## Run the release on a PC

Extract the entire release ZIP. With Python 3 installed, open a terminal in the extracted folder and run the command for your computer.

Windows

    py -3 -m http.server 8780 --bind 127.0.0.1 --directory site

macOS or Linux

    python3 -m http.server 8780 --bind 127.0.0.1 --directory site

Open http://localhost:8780 in your browser. Leave the terminal open while using the app.

## Give staff access on phones and PCs

Serve the contents of the site folder at the root of an HTTPS website that staff can reach. Open that website in Safari, Chrome, or Edge. On phones use the bottom navigation to switch modules. On larger screens use the left navigation. The branch selector controls the product stock view and the initial receiving branch.

## Scan a label

In **Бараа**, tap the scanner next to search. In **Орлого → Орлого нэмэх**, open **Баркод уншуулах / бараа хайж нэмэх** and tap the camera next to the search field. Allow camera access and center one label in view. The scanner closes after each successful read. In receiving, an exact unique code adds one unit to the selection. Choose the variant when multiple variants share a code, then tap **Нэмэх** to add the selection to the draft.

QR labels should contain the registered barcode, SKU or product reference as plain text. The scanner uses the local camera and decodes frames on the device. Phone camera access requires HTTPS. On the host computer, localhost works as well.

Barcode decoding uses the bundled @zxing/library 0.21.3. Its license is in web/vendor/zxing/LICENSE in the source and vendor/zxing/LICENSE in the built site.

## Develop

From the warehouse directory in the Oyudent-Pos checkout, run the following commands with Flutter installed.

    flutter pub get
    flutter run -d chrome

Build for deployment with local rendering resources.

    flutter build web --no-web-resources-cdn

The output is in build/web. The parent Flutter package supplies the shared API client, inventory screens, and receiving logic.
