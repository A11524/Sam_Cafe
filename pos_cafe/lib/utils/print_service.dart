import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:intl/intl.dart';
import 'package:sunmi_printer_plus/enums.dart';
import 'package:sunmi_printer_plus/sunmi_printer_plus.dart';

class PrintService {
  static final NumberFormat _currency = NumberFormat('#,##0', 'en_US');
  static bool _isSunmiBound = false;

  static Future<void> init() async {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      try {
        final bool? result = await SunmiPrinter.bindingPrinter();
        _isSunmiBound = result ?? false;
        if (_isSunmiBound) {
          await SunmiPrinter.initPrinter();
        }
      } catch (e) {
        _isSunmiBound = false;
        debugPrint('Không tìm thấy dịch vụ máy in Sunmi: $e');
      }
    }
  }

  /// Tải font an toàn cho Android 6.0: ưu tiên font cục bộ -> Google Fonts -> font mặc định
  static Future<pw.ThemeData> _getSafePdfTheme() async {
    try {
      final regData = await rootBundle.load('assets/fonts/Roboto-Regular.ttf');
      final boldData = await rootBundle.load('assets/fonts/Roboto-Bold.ttf');
      pw.Font? italicFont;
      try {
        final italicData = await rootBundle.load('assets/fonts/Roboto-Italic.ttf');
        italicFont = pw.Font.ttf(italicData);
      } catch (_) {
        italicFont = pw.Font.ttf(regData);
      }
      return pw.ThemeData.withFont(
        base: pw.Font.ttf(regData),
        bold: pw.Font.ttf(boldData),
        italic: italicFont,
      );
    } catch (_) {
      try {
        final fontRegular = await PdfGoogleFonts.robotoRegular();
        final fontBold = await PdfGoogleFonts.robotoBold();
        final fontItalic = await PdfGoogleFonts.robotoItalic();
        return pw.ThemeData.withFont(
          base: fontRegular,
          bold: fontBold,
          italic: fontItalic,
        );
      } catch (e) {
        debugPrint('Lỗi tải font mạng trên Android 6.0, dùng font dự phòng: $e');
        return pw.ThemeData.withFont(
          base: pw.Font.helvetica(),
          bold: pw.Font.helveticaBold(),
          italic: pw.Font.helveticaOblique(),
        );
      }
    }
  }

  static Future<void> _executeDirectPrint(pw.Document pdf, String documentName) async {
    final Uint8List pdfBytes = await pdf.save();

    // 1. NẾU CHẠY TRÊN MÁY SUNMI (ANDROID): In trực tiếp ra giấy nhiệt 80mm
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      if (!_isSunmiBound) {
        await init();
      }

      if (_isSunmiBound) {
        try {
          await SunmiPrinter.startTransactionPrint(true);
          await SunmiPrinter.setAlignment(SunmiPrintAlign.CENTER);

          // Giảm DPI xuống 150 để tránh tràn bộ đệm 1MB (TransactionTooLargeException) trên Android 6.0
          await for (final page in Printing.raster(pdfBytes, dpi: 150)) {
            final Uint8List pngBytes = await page.toPng();
            await SunmiPrinter.printImage(pngBytes);
          }

          await SunmiPrinter.lineWrap(3);
          await SunmiPrinter.cut();
          await SunmiPrinter.exitTransactionPrint(true);
          return;
        } catch (e) {
          debugPrint('Lỗi in phần cứng Sunmi, chuyển sang dự phòng: $e');
        }
      }
    }

    // 2. NẾU CHẠY TRÊN TRÌNH DUYỆT WEB HOẶC ĐIỆN THOẠI THƯỜNG
    try {
      final printers = await Printing.listPrinters();
      if (printers.isNotEmpty) {
        final defaultPrinter = printers.firstWhere((p) => p.isDefault, orElse: () => printers.first);
        await Printing.directPrintPdf(
          printer: defaultPrinter,
          onLayout: (PdfPageFormat format) async => pdfBytes,
          format: PdfPageFormat.roll80,
          name: documentName,
        );
      } else {
        await Printing.layoutPdf(
          onLayout: (PdfPageFormat format) async => pdfBytes,
          format: PdfPageFormat.roll80,
          name: documentName,
        );
      }
    } catch (e) {
      debugPrint('Lỗi trình in dự phòng: $e');
    }
  }

  // 1. IN PHIẾU BẾP / PHA CHẾ
  static Future<void> printKitchenTicket(String tableName, List items) async {
    final pdf = pw.Document();
    final String time = DateFormat('HH:mm - dd/MM/yyyy').format(DateTime.now());
    final pdfTheme = await _getSafePdfTheme();

    pdf.addPage(pw.Page(
      pageFormat: PdfPageFormat.roll80,
      margin: const pw.EdgeInsets.all(10),
      theme: pdfTheme,
      build: (pw.Context context) {
        return pw.Column(
          mainAxisSize: pw.MainAxisSize.min,
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Center(child: pw.Text('PHIẾU PHA CHẾ / BẾP', style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold))),
            pw.Divider(borderStyle: pw.BorderStyle.dashed),
            pw.Text('Bàn: $tableName', style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold)),
            pw.Text('Thời gian: $time', style: const pw.TextStyle(fontSize: 10)),
            pw.Divider(borderStyle: pw.BorderStyle.dashed),
            pw.SizedBox(height: 5),
            ...items.map((item) => pw.Padding(
              padding: const pw.EdgeInsets.only(bottom: 8),
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Row(
                    mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                    children: [
                      pw.Expanded(child: pw.Text('${item['name']}', style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold))),
                      pw.Text('x${item['quantity']}', style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold)),
                    ],
                  ),
                  if (item['note'] != null && item['note'].toString().isNotEmpty)
                    pw.Text('  * Ghi chú: ${item['note']}', style: const pw.TextStyle(fontSize: 10, fontStyle: pw.FontStyle.italic)),
                ],
              ),
            )),
            pw.SizedBox(height: 10),
            pw.Divider(borderStyle: pw.BorderStyle.dashed),
            pw.Center(child: pw.Text('--- HẾT ---', style: const pw.TextStyle(fontSize: 10))),
          ],
        );
      },
    ));

    await _executeDirectPrint(pdf, 'Bep_$tableName');
  }

  // 2. IN HÓA ĐƠN THANH TOÁN (BILL)
  static Future<void> printCustomerReceipt(String tableName, int totalAmount, List items) async {
    final pdf = pw.Document();
    final String time = DateFormat('HH:mm:ss - dd/MM/yyyy').format(DateTime.now());
    final pdfTheme = await _getSafePdfTheme();

    pdf.addPage(pw.Page(
      pageFormat: PdfPageFormat.roll80,
      margin: const pw.EdgeInsets.all(10),
      theme: pdfTheme,
      build: (pw.Context context) {
        return pw.Column(
          mainAxisSize: pw.MainAxisSize.min,
          crossAxisAlignment: pw.CrossAxisAlignment.center,
          children: [
            pw.Text('SAM CAFE', style: pw.TextStyle(fontSize: 20, fontWeight: pw.FontWeight.bold)),
            pw.Text('Địa chỉ: Phan Đình Phùng, Phường Châu Phú A, Châu Đốc', style: const pw.TextStyle(fontSize: 10), textAlign: pw.TextAlign.center),
            pw.SizedBox(height: 10),
            pw.Text('HÓA ĐƠN THANH TOÁN', style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold)),
            pw.Divider(borderStyle: pw.BorderStyle.dashed),
            pw.Container(
              alignment: pw.Alignment.centerLeft,
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text('Bàn: $tableName', style: const pw.TextStyle(fontSize: 12)),
                  pw.Text('Ngày: $time', style: const pw.TextStyle(fontSize: 12)),
                ],
              ),
            ),
            pw.Divider(borderStyle: pw.BorderStyle.dashed),
            ...items.map((item) => pw.Padding(
              padding: const pw.EdgeInsets.symmetric(vertical: 2),
              child: pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Expanded(child: pw.Text('${item['name']} (x${item['quantity']})', style: const pw.TextStyle(fontSize: 10))),
                  pw.Text('${_currency.format(item['price'] * item['quantity'])}đ', style: const pw.TextStyle(fontSize: 10)),
                ],
              ),
            )),
            pw.Divider(),
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text('TỔNG CỘNG:', style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold)),
                pw.Text('${_currency.format(totalAmount)}đ', style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold)),
              ],
            ),
            pw.Divider(borderStyle: pw.BorderStyle.dashed),
            pw.SizedBox(height: 10),
            pw.Text('Cảm ơn quý khách!', style: const pw.TextStyle(fontSize: 10, fontStyle: pw.FontStyle.italic)),
          ],
        );
      },
    ));

    await _executeDirectPrint(pdf, 'Bill_$tableName');
  }

  // 3. IN PHIẾU KẾT CA
  static Future<void> printShiftReport(int invoiceCount, int totalRevenue, int startingCash, int actualCash, int difference) async {
    final pdf = pw.Document();
    final String time = DateFormat('HH:mm:ss - dd/MM/yyyy').format(DateTime.now());
    final expectedCash = startingCash + totalRevenue;
    final pdfTheme = await _getSafePdfTheme();

    pdf.addPage(pw.Page(
      pageFormat: PdfPageFormat.roll80,
      margin: const pw.EdgeInsets.all(10),
      theme: pdfTheme,
      build: (pw.Context context) {
        return pw.Column(
          mainAxisSize: pw.MainAxisSize.min,
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Center(child: pw.Text('SAM CAFE', style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold))),
            pw.Center(child: pw.Text('BÁO CÁO KẾT CA', style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold))),
            pw.Divider(borderStyle: pw.BorderStyle.dashed),
            pw.Text('Thời gian: $time', style: const pw.TextStyle(fontSize: 10)),
            pw.Divider(borderStyle: pw.BorderStyle.dashed),
            pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [pw.Text('Tổng hóa đơn:'), pw.Text('$invoiceCount')]),
            pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [pw.Text('Doanh thu ca:'), pw.Text('${_currency.format(totalRevenue)}đ')]),
            pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [pw.Text('Tiền đầu ca:'), pw.Text('${_currency.format(startingCash)}đ')]),
            pw.Divider(),
            pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
              pw.Text('TIỀN CẦN CÓ:', style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
              pw.Text('${_currency.format(expectedCash)}đ', style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
            ]),
            pw.SizedBox(height: 5),
            pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [pw.Text('Tiền thực tế:'), pw.Text('${_currency.format(actualCash)}đ')]),
            pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
              pw.Text('Chênh lệch:'),
              pw.Text('${difference > 0 ? '+' : ''}${_currency.format(difference)}đ'),
            ]),
            pw.SizedBox(height: 20),
            pw.Divider(borderStyle: pw.BorderStyle.dashed),
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Column(children: [pw.Text('Nhân viên'), pw.SizedBox(height: 30), pw.Text('(Ký tên)')]),
                pw.Column(children: [pw.Text('Quản lý'), pw.SizedBox(height: 30), pw.Text('(Ký tên)')]),
              ],
            ),
          ],
        );
      },
    ));

    await _executeDirectPrint(pdf, 'Bao_Cao_Ket_Ca');
  }
}