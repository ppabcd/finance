import XCTest
@testable import Finance

/// Reading mail on the Mac: the raw-receipt fallback and Gmail's forwarding confirmation.
final class MailReadingTests: XCTestCase {
    private func latin1(_ lines: [String]) -> String {
        MailDecoding.latin1Text(Data(lines.joined(separator: "\r\n").utf8))
    }

    func testMultipartWithQuotedPrintableAndBase64Parts() {
        let html = Data("<p>Kode&nbsp;kamu:</p><td><b>482913</b></td>".utf8).base64EncodedString()
        let mail = MailMessage(raw: latin1([
            #"From: "Dicoding Indonesia" <noreply@dicoding.com>"#,
            "Subject: =?UTF-8?B?S29kZSB2ZXJpZmlrYXNp?=",
            #"Content-Type: multipart/alternative; boundary="b1""#, "",
            "--b1", "Content-Type: text/plain; charset=utf-8", "Content-Transfer-Encoding: quoted-printable", "",
            "Kode kamu: 482=", "913 =E2=80=94 jangan dibagikan",
            "--b1", "Content-Type: text/html; charset=utf-8", "Content-Transfer-Encoding: base64", "",
            html, "--b1--",
        ]))
        XCTAssertEqual(mail.subject, "Kode verifikasi")
        XCTAssertEqual(mail.plainText.trimmingCharacters(in: .whitespacesAndNewlines), "Kode kamu: 482913 — jangan dibagikan")
        XCTAssertNotNil(mail.htmlText().range(of: #"Kode kamu:\s+482913"#, options: .regularExpression))
    }

    func testFoldedHeadersAndBareAddressSender() {
        let mail = MailMessage(raw: "From: noreply@github.com\r\nSubject: Your\r\n code\r\n\r\nbody")
        XCTAssertEqual(mail.subject, "Your code")
    }

    func testHTMLIsUsedWhenThePlainPartHasNoCode() {
        let mail = MailMessage(raw: latin1([
            "From: Bank <otp@bank.test>", "Subject: Verifikasi transaksi", #"Content-Type: multipart/alternative; boundary="b2""#, "",
            "--b2", "Content-Type: text/plain", "", "Your email app can't show this message. Open it in a browser.",
            "--b2", "Content-Type: text/html", "", "<style>p{}</style><p>Kode OTP kamu</p><h1>739 120</h1>", "--b2--",
        ]))
        XCTAssertEqual(CodeExtractor.code(in: mail), "739120")
    }

    func testGmailLinkOnlyConfirmationYieldsItsLink() {
        let link = "https://mail-settings.google.com/mail/vf-%5BANGjdJ%5D-abc&amp;x=1"
        let mail = MailMessage(raw: latin1([
            "From: Gmail Team <forwarding-noreply@google.com>", "Subject: Gmail Forwarding Confirmation", "Content-Type: text/html", "",
            #"<p>Click to confirm:</p><a href="\#(link)">\#(link)</a>"#,
        ]))
        XCTAssertNil(CodeExtractor.code(in: mail))
        XCTAssertEqual(CodeExtractor.gmailConfirmationLink(in: mail), "https://mail-settings.google.com/mail/vf-%5BANGjdJ%5D-abc&x=1")
        XCTAssertNil(CodeExtractor.gmailConfirmationLink(in: MailMessage(raw: "\r\n\r\nhttps://evil.test/mail/x")))
    }

    func testHostileHTMLStaysFast() {
        let raw = "From: a@x.co\r\nContent-Type: text/html\r\n\r\n"
            + String(repeating: "<style", count: 8000) + String(repeating: "<", count: 20000) + "&#99999999; code 123456"
        let started = Date()
        _ = MailMessage(raw: raw).htmlText()
        XCTAssertLessThan(Date().timeIntervalSince(started), 2)
    }
}

final class CodeExtractorTests: XCTestCase {
    private func code(_ subject: String, _ body: String) -> String? {
        CodeExtractor.code(subject: subject, text: body)
    }

    func testCommonShapes() {
        XCTAssertEqual(code("482913 is your Instagram code", "Someone tried to log in."), "482913")
        XCTAssertEqual(code("Kode Verifikasi", "Kode OTP Anda adalah 482913. Jangan berikan kode ini kepada siapa pun."), "482913")
        XCTAssertEqual(code("Sign in to Dicoding", "Hi Alex,\nYour verification code is:\n\n591 044\n\nIt expires in 10 minutes."), "591044")
        XCTAssertEqual(code("[GitHub] Please verify your device", "Verification code: 12345678"), "12345678")
        XCTAssertEqual(code("Your login code", "Use this code to sign in: K7Q2ZP"), "K7Q2ZP")
        XCTAssertEqual(code("(#857120394) Gmail Forwarding Confirmation", "Confirmation code: 857120394\n\nTo allow..."), "857120394")
    }

    func testOrdersPricesAndNewslettersYieldNothing() {
        XCTAssertNil(code("Pembayaran berhasil", "Pesanan #123456 sudah dibayar.\nTotal Rp 150.000\nTanggal 06/12/2026"))
        XCTAssertNil(code("Weekly digest", "Here are 12 new articles for you.\nUnsubscribe"))
        XCTAssertEqual(code("Security code", "Copyright 2026\nYour security code is 318822\nPrice: $1999"), "318822")
    }
}
