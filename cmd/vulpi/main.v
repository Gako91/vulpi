// Command vulpi is the Vulpi command entry point.
module main

import os

// main is the program entry point.
fn main() {
	exit(run_cli(os.args))
}
