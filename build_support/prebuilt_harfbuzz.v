module build_support

import os

// HarfBuzz is the largest single native compile of a Witty build. github.com/vlang/harfbuzz
// publishes it precompiled (-O3, with its FreeType integration as a separate member) for
// macOS and glibc Linux; builds of those targets download the archive and its headers
// instead of compiling harfbuzz.cc. WITTY_HARFBUZZ_SOURCE=1 compiles it as before.
const prebuilt_harfbuzz_release = 'https://github.com/vlang/harfbuzz/releases/download/v15.1.0-2/'
const prebuilt_harfbuzz_headers = PrebuiltFile{
	name:   'harfbuzz-15.1.0-include.tar.gz'
	sha256: 'f7b58002cdd7c30788f67c6c6ff5de5b98ecc550c4f01408d93465d9791c87db'
}
const prebuilt_harfbuzz_archives = {
	'macos-arm64': PrebuiltFile{
		name:   'harfbuzz-15.1.0-macos-arm64.a'
		sha256: 'b855fa5da36a96d3314ca72fcb806d0f3f3b6c0b4b4bd7697378c7b067da3616'
	}
	'macos-amd64': PrebuiltFile{
		name:   'harfbuzz-15.1.0-macos-amd64.a'
		sha256: 'df3ba02ffc66e4413264c4b56a9c26384dbd9ae4b5e2be19b71db08125ff4323'
	}
	'linux-amd64': PrebuiltFile{
		name:   'harfbuzz-15.1.0-linux-amd64.a'
		sha256: 'efb356affd05deb0cf9da6fa455d6622d7e822ed722e623ae671a3378ee2c96c'
	}
	'linux-arm64': PrebuiltFile{
		name:   'harfbuzz-15.1.0-linux-arm64.a'
		sha256: '5fe014f5f8592c274f6f6160e2b9af250650d68899f6f052448373b1a8ff30bf'
	}
}

// prebuilt_harfbuzz_target names the release target of the build target, or is empty when
// the release has no archive for it.
fn (d Driver) prebuilt_harfbuzz_target() string {
	if os.getenv('WITTY_HARFBUZZ_SOURCE') == '1' { return '' }
	target := d.prebuilt_target()
	return if target in prebuilt_harfbuzz_archives { target } else { '' }
}

// prebuilt_harfbuzz downloads the HarfBuzz archive of the target and returns its path.
fn (d Driver) prebuilt_harfbuzz(target string) !string {
	return d.download_prebuilt(prebuilt_harfbuzz_release, prebuilt_harfbuzz_archives[target] or {
		return error('no prebuilt HarfBuzz for ${target}')
	})
}

// prebuilt_harfbuzz_include extracts the headers of the prebuilt HarfBuzz and returns the
// directory that holds them.
fn (d Driver) prebuilt_harfbuzz_include() !string {
	path := d.cache_path('deps', 'harfbuzz-prebuilt')
	marker := os.join_path(path, '.source-checksum')
	if (os.read_file(marker) or { '' }) != prebuilt_harfbuzz_headers.sha256 {
		archive := d.download_prebuilt(prebuilt_harfbuzz_release, prebuilt_harfbuzz_headers)!
		if os.exists(path) { os.rmdir_all(path)! }
		os.mkdir_all(path)!
		checked_process(d.cfg.root, [archive_tool(archive), 'xf', repo_relative(d.cfg.root, archive),
			'--strip-components=1', '-C', repo_relative(d.cfg.root, path)])!
		os.write_file(marker, prebuilt_harfbuzz_headers.sha256)!
	}
	return os.join_path(path, 'harfbuzz')
}
