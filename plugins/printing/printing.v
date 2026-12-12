// Module vulpi.plugins.printing provides the webview print and PDF
// export capability contract and command adapter hooks for Vulpi.
//
// It validates print and PDF export options (copies, scale, margins,
// path traversal checks) and delegates execution to a host-attached
// webview print/PDF hook, failing closed when no native print backend
// is attached.
module printing

// PageSize identifies standard paper formats for printing and PDF export.
pub enum PageSize {
	a4
	letter
	legal
	tabloid
	custom
}

// Orientation selects portrait or landscape page layout.
pub enum Orientation {
	portrait
	landscape
}

// Margins specifies page margins in millimeters.
pub struct Margins {
pub:
	// top_mm is the top page margin in millimeters.
	top_mm f64 = 10.0
	// right_mm is the right page margin in millimeters.
	right_mm f64 = 10.0
	// bottom_mm is the bottom page margin in millimeters.
	bottom_mm f64 = 10.0
	// left_mm is the left page margin in millimeters.
	left_mm f64 = 10.0
}

// PrintOptions configures a webview print dialog or silent print request.
pub struct PrintOptions {
pub:
	// window is the target webview window name.
	window string = 'main'
	// silent suppresses the native print dialog when supported.
	silent bool
	// copies is the requested number of printed copies (`1..999`).
	copies int = 1
	// orientation selects portrait or landscape printing.
	orientation Orientation = .portrait
	// page_size selects the paper size.
	page_size PageSize = .a4
	// print_background includes CSS backgrounds when true.
	print_background bool = true
}

// PdfExportOptions configures exporting a webview document to a PDF file.
pub struct PdfExportOptions {
pub:
	// window is the target webview window name.
	window string = 'main'
	// output_path is the destination `.pdf` file path.
	output_path string
	// orientation selects portrait or landscape layout.
	orientation Orientation = .portrait
	// page_size selects the target PDF page size.
	page_size PageSize = .a4
	// margins defines page margins in millimeters.
	margins Margins
	// print_background includes CSS backgrounds when true.
	print_background bool = true
	// scale is the rendering scale factor (`0.1..2.0`).
	scale f64 = 1.0
}

// PrintResult reports the outcome of a print or PDF export invocation.
pub struct PrintResult {
pub:
	// ok is true when the native webview print/PDF hook succeeded.
	ok bool
	// output_path is the destination file path for PDF exports.
	output_path string
	// bytes_written is the number of PDF bytes written when known.
	bytes_written int
	// detail carries optional status context from the webview backend.
	detail string
}

// PrintHook executes a validated webview print request.
pub type PrintHook = fn (opts PrintOptions) !PrintResult

// PdfExportHook executes a validated webview PDF export request.
pub type PdfExportHook = fn (opts PdfExportOptions) !PrintResult

// PrintManager validates print/PDF requests and dispatches to host hooks.
pub struct PrintManager {
pub:
	// print_fn handles native webview printing when attached.
	print_fn ?PrintHook
	// export_pdf_fn handles native webview PDF export when attached.
	export_pdf_fn ?PdfExportHook
}

// parse_page_size parses a case-insensitive paper size label.
pub fn parse_page_size(name string) !PageSize {
	return match name.trim_space().to_lower() {
		'', 'a4' { PageSize.a4 }
		'letter' { PageSize.letter }
		'legal' { PageSize.legal }
		'tabloid' { PageSize.tabloid }
		'custom' { PageSize.custom }
		else { error('vulpi.plugins.printing: unsupported page size "${name}"') }
	}
}

// parse_orientation parses `portrait` or `landscape`.
pub fn parse_orientation(name string) !Orientation {
	return match name.trim_space().to_lower() {
		'', 'portrait' { Orientation.portrait }
		'landscape' { Orientation.landscape }
		else { error('vulpi.plugins.printing: unsupported orientation "${name}"') }
	}
}

// validate_print_options verifies `opts` before passing to a webview hook.
pub fn validate_print_options(opts PrintOptions) ! {
	if opts.window.trim_space() == '' {
		return error('vulpi.plugins.printing: window must not be empty')
	}
	if opts.copies < 1 || opts.copies > 999 {
		return error('vulpi.plugins.printing: copies must be between 1 and 999')
	}
}

// validate_pdf_options verifies `opts`, rejecting traversal and invalid scales/margins.
pub fn validate_pdf_options(opts PdfExportOptions) ! {
	if opts.window.trim_space() == '' {
		return error('vulpi.plugins.printing: window must not be empty')
	}
	path := opts.output_path.trim_space()
	if path == '' {
		return error('vulpi.plugins.printing: output_path must not be empty')
	}
	if path.contains('\0') {
		return error('vulpi.plugins.printing: output_path contains null byte')
	}
	for seg in path.replace('\\', '/').split('/') {
		if seg == '..' {
			return error('vulpi.plugins.printing: output_path traversal denied')
		}
	}
	if !path.to_lower().ends_with('.pdf') {
		return error('vulpi.plugins.printing: output_path must end with .pdf')
	}
	if opts.scale < 0.1 || opts.scale > 2.0 {
		return error('vulpi.plugins.printing: scale must be between 0.1 and 2.0')
	}
	if opts.margins.top_mm < 0 || opts.margins.right_mm < 0 || opts.margins.bottom_mm < 0
		|| opts.margins.left_mm < 0 {
		return error('vulpi.plugins.printing: margins must be non-negative')
	}
}

// print validates `opts` and invokes `print_fn`, failing closed if unattached.
pub fn (pm PrintManager) print(opts PrintOptions) !PrintResult {
	validate_print_options(opts)!
	if hook := pm.print_fn {
		return hook(opts)!
	}
	return error('vulpi.plugins.printing: no webview print hook attached')
}

// export_pdf validates `opts` and invokes `export_pdf_fn`, failing closed if unattached.
pub fn (pm PrintManager) export_pdf(opts PdfExportOptions) !PrintResult {
	validate_pdf_options(opts)!
	if hook := pm.export_pdf_fn {
		return hook(opts)!
	}
	return error('vulpi.plugins.printing: no webview PDF export hook attached')
}
