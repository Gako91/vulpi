// Cross-cutting bundler metadata: SHA256SUMS, CycloneDX SBOM, and SPDX SBOM
// emission for produced Vulpi distribution artifacts.
module bundler

import crypto.sha256
import encoding.hex
import json2
import os

// compute_sha256_file computes the lowercase hex SHA-256 digest of `path`
// using bounded 64 KiB streaming reads.
pub fn compute_sha256_file(path string) !string {
	if !os.is_file(path) {
		return error('bundler.metadata: file not found: ${path}')
	}
	mut f := os.open(path)!
	defer { f.close() }
	mut hasher := sha256.new()
	mut buf := []u8{len: 65536}
	for {
		n := f.read(mut buf) or { break }
		if n <= 0 {
			break
		}
		hasher.write(buf[..n])!
	}
	return hex.encode(hasher.sum([]u8{}))
}

// generate_sha256sums computes deterministic `SHA256SUMS` lines sorted by
// relative path for `rel_paths` inside `base_dir`.
pub fn generate_sha256sums(base_dir string, rel_paths []string) !string {
	mut sorted := rel_paths.clone()
	sorted.sort()
	mut lines := []string{cap: sorted.len}
	for rel in sorted {
		full := os.join_path(base_dir, rel)
		digest := compute_sha256_file(full)!
		clean_rel := rel.replace('\\', '/')
		lines << '${digest}  ${clean_rel}'
	}
	return lines.join('\n') + if lines.len > 0 { '\n' } else { '' }
}

// write_sha256sums writes deterministic `SHA256SUMS` to `out_path`.
pub fn write_sha256sums(base_dir string, rel_paths []string, out_path string) !string {
	content := generate_sha256sums(base_dir, rel_paths)!
	os.mkdir_all(os.dir(out_path))!
	os.write_file(out_path, content)!
	return out_path
}

struct CycloneDxHash {
	alg     string
	content string
}

struct CycloneDxComponent {
	comp_type string @[json: 'type']
	name      string
	version   string
	hashes    []CycloneDxHash
}

struct CycloneDxMetadata {
	timestamp string
	component CycloneDxComponent
}

struct CycloneDxBom {
	bom_format   string @[json: 'bomFormat']
	spec_version string @[json: 'specVersion']
	version      int
	metadata     CycloneDxMetadata
	components   []CycloneDxComponent
}

// generate_cyclonedx_sbom generates a CycloneDX 1.5 JSON SBOM for `c` and
// its artifact SHA-256 digests (`relpath -> sha256`).
pub fn (c PackageConfig) generate_cyclonedx_sbom(artifact_hashes map[string]string) !string {
	c.validate()!
	mut keys := artifact_hashes.keys()
	keys.sort()
	mut components := []CycloneDxComponent{cap: keys.len}
	for k in keys {
		components << CycloneDxComponent{
			comp_type: 'file'
			name:      k
			version:   c.version
			hashes:    [CycloneDxHash{
				alg:     'SHA-256'
				content: artifact_hashes[k]
			}]
		}
	}
	bom := CycloneDxBom{
		bom_format:   'CycloneDX'
		spec_version: '1.5'
		version:      1
		metadata:     CycloneDxMetadata{
			timestamp: '1970-01-01T00:00:00Z'
			component: CycloneDxComponent{
				comp_type: 'application'
				name:      c.name
				version:   c.version
			}
		}
		components:   components
	}
	return json2.encode(bom, prettify: true, indent_string: '  ')
}

struct SpdxChecksum {
	algorithm      string
	checksum_value string @[json: 'checksumValue']
}

struct SpdxPackage {
	name              string
	spdx_id           string @[json: 'SPDXID']
	version_info      string @[json: 'versionInfo']
	download_location string @[json: 'downloadLocation']
	license_concluded string @[json: 'licenseConcluded']
	checksums         []SpdxChecksum
}

struct SpdxCreationInfo {
	created  string
	creators []string
}

struct SpdxDocument {
	spdx_version       string @[json: 'spdxVersion']
	data_license       string @[json: 'dataLicense']
	spdx_id            string @[json: 'SPDXID']
	name               string
	document_namespace string           @[json: 'documentNamespace']
	creation_info      SpdxCreationInfo @[json: 'creationInfo']
	packages           []SpdxPackage
}

// generate_spdx_sbom generates an SPDX 2.3 JSON SBOM for `c` and its
// artifact SHA-256 digests (`relpath -> sha256`).
pub fn (c PackageConfig) generate_spdx_sbom(artifact_hashes map[string]string) !string {
	c.validate()!
	lic := if c.license.trim_space() != '' { c.license.trim_space() } else { 'MIT' }
	mut keys := artifact_hashes.keys()
	keys.sort()
	mut pkgs := []SpdxPackage{cap: keys.len + 1}
	pkgs << SpdxPackage{
		name:              c.name
		spdx_id:           'SPDXRef-Package-${c.name}'
		version_info:      c.version
		download_location: if c.homepage != '' { c.homepage } else { 'NOASSERTION' }
		license_concluded: lic
	}
	for i, k in keys {
		pkgs << SpdxPackage{
			name:              k
			spdx_id:           'SPDXRef-Artifact-${i}'
			version_info:      c.version
			download_location: 'NOASSERTION'
			license_concluded: lic
			checksums:         [SpdxChecksum{
				algorithm:      'SHA256'
				checksum_value: artifact_hashes[k]
			}]
		}
	}
	doc := SpdxDocument{
		spdx_version:       'SPDX-2.3'
		data_license:       'CC0-1.0'
		spdx_id:            'SPDXRef-DOCUMENT'
		name:               '${c.name}-${c.version}'
		document_namespace: 'https://vulpi-apps.github.io/spdx/${c.name}-${c.version}'
		creation_info:      SpdxCreationInfo{
			created:  '1970-01-01T00:00:00Z'
			creators: ['Tool: vulpi-bundler']
		}
		packages:           pkgs
	}
	return json2.encode(doc, prettify: true, indent_string: '  ')
}
