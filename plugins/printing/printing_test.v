module printing

// test_validation_rules verifies print and PDF export validation.
fn test_validation_rules() {
	validate_print_options(PrintOptions{ window: 'main', copies: 2 })!
	validate_print_options(PrintOptions{ window: 'main', copies: 0 }) or {
		assert err.msg().contains('copies')
		validate_pdf_options(PdfExportOptions{
			window:      'main'
			output_path: '../evil.pdf'
		}) or {
			assert err.msg().contains('traversal')
			validate_pdf_options(PdfExportOptions{
				window:      'main'
				output_path: 'out.txt'
			}) or {
				assert err.msg().contains('.pdf')
				return
			}
			assert false, 'expected .pdf extension check'
		}
		assert false, 'expected traversal rejection'
	}
	assert false, 'expected invalid copies rejection'
}

// test_print_manager_fails_closed_without_hook_and_invokes_when_attached covers hooks.
fn test_print_manager_fails_closed_without_hook_and_invokes_when_attached() {
	unattached := PrintManager{}
	unattached.print(PrintOptions{}) or {
		assert err.msg().contains('no webview print hook')
		unattached.export_pdf(PdfExportOptions{ output_path: 'doc.pdf' }) or {
			assert err.msg().contains('no webview PDF export hook')
			attached := PrintManager{
				print_fn:      fn (opts PrintOptions) !PrintResult {
					return PrintResult{ ok: true, detail: 'printed:${opts.window}:${opts.copies}' }
				}
				export_pdf_fn: fn (opts PdfExportOptions) !PrintResult {
					return PrintResult{ ok: true, output_path: opts.output_path, bytes_written: 1234 }
				}
			}
			pr := attached.print(PrintOptions{ window: 'editor', copies: 3 })!
			assert pr.ok
			assert pr.detail == 'printed:editor:3'
			pdf := attached.export_pdf(PdfExportOptions{ output_path: 'exports/report.pdf' })!
			assert pdf.ok
			assert pdf.output_path == 'exports/report.pdf'
			assert pdf.bytes_written == 1234
			return
		}
		assert false, 'expected unattached export_pdf error'
	}
	assert false, 'expected unattached print error'
}
