module build_support

import crypto.sha256
import os

// Native libraries that github.com/vlang publishes precompiled for macOS and glibc Linux:
// builds of those targets download their archives instead of compiling the sources.
// The archives come from the same upstream sources as Witty's bundled copies, so Witty's
// headers match them.

struct PrebuiltFile {
	name   string
	sha256 string
}

// PrebuiltRelease is a GitHub release of a vlang package and its archive for each target.
struct PrebuiltRelease {
	url      string
	archives map[string]PrebuiltFile
}

// prebuilt_shader_libraries are glslang and SPIRV-Cross, as native_shaders compiles them:
// glslang 14.2.0 with its C interface, SPIRV-Cross with its GLSL and MSL backends.
const prebuilt_shader_libraries = {
	'glslang':     PrebuiltRelease{
		url:      'https://github.com/vlang/glslang/releases/download/v14.2.0/'
		archives: {
			'macos-arm64': PrebuiltFile{'glslang-14.2.0-macos-arm64.a', '085e03c45d46757480db079aaa05119072198fb5dd81c846c53deb909ab0032c'}
			'macos-amd64': PrebuiltFile{'glslang-14.2.0-macos-amd64.a', 'dec8de1f22997acdc2e5b9dfef56431fa82f4a9eddab818d6767f304788f37bf'}
			'linux-amd64': PrebuiltFile{'glslang-14.2.0-linux-amd64.a', 'ad63d69b16ea0bdd37415ff3fcdc28456f6e4a21a0ad597186ba07f6eb9ba019'}
			'linux-arm64': PrebuiltFile{'glslang-14.2.0-linux-arm64.a', '51cb9d455a81cd0f053311c78b814a630e265f9f857833f2fd2cebc2cb850a87'}
		}
	}
	'spirv_cross': PrebuiltRelease{
		url:      'https://github.com/vlang/spirv-cross/releases/download/v0.59.0/'
		archives: {
			'macos-arm64': PrebuiltFile{'spirv-cross-0.59.0-macos-arm64.a', 'dbe9ee13a83018f54fe1d5e0a4abd1b48f2e4088cc69389da8606ddaebe02a72'}
			'macos-amd64': PrebuiltFile{'spirv-cross-0.59.0-macos-amd64.a', 'f25d04bc430d0480c8d83ead79f937ce673ce96ca46189ada5637b1b647d46b7'}
			'linux-amd64': PrebuiltFile{'spirv-cross-0.59.0-linux-amd64.a', '78765ced0769c3b6c611145a177e629654a7147ad93e0ff2963dab7954fb6018'}
			'linux-arm64': PrebuiltFile{'spirv-cross-0.59.0-linux-arm64.a', 'c8ae6bf3d7efc74808538abed91ea3340ab62ec8cdf15daa9bdc39e819b0ca8c'}
		}
	}
}

// prebuilt_target names the release target of the build target, or is empty when vlang
// publishes no archives for it.
fn (d Driver) prebuilt_target() string {
	arch := match d.cfg.target.arch {
		'aarch64' { 'arm64' }
		'x86_64' { 'amd64' }
		else { return '' }
	}
	os_name := match d.cfg.target.os {
		'macos' {
			if d.cfg.target.abi == '' { 'macos' } else { '' }
		}
		'linux' {
			if d.cfg.target.abi in ['', 'gnu'] { 'linux' } else { '' }
		}
		else { '' }
	}
	return if os_name == '' { '' } else { '${os_name}-${arch}' }
}

// prebuilt_shader_library downloads the archive of a native_shaders library for the target
// and returns its path, or returns an empty path when the library has to be compiled.
// WITTY_SHADERS_SOURCE=1 compiles glslang and SPIRV-Cross from the bundled sources.
fn (d Driver) prebuilt_shader_library(name string) !string {
	if os.getenv('WITTY_SHADERS_SOURCE') == '1' { return '' }
	release := prebuilt_shader_libraries[name] or { return '' }
	file := release.archives[d.prebuilt_target()] or { return '' }
	return d.download_prebuilt(release.url, file)
}

// download_prebuilt downloads a release file once, verifying its checksum.
fn (d Driver) download_prebuilt(release_url string, file PrebuiltFile) !string {
	path := d.cache_path('downloads', file.name)
	if !os.is_file(path) {
		os.mkdir_all(os.dir(path))!
		temporary := path + '.partial'
		checked_process(d.cfg.root, ['curl', '--fail', '--location', '--silent', '--show-error',
			'--retry', '5', '--retry-all-errors', '--output', temporary, release_url + file.name])!
		if sha256.sum(os.read_bytes(temporary)!).hex() != file.sha256 {
			os.rm(temporary) or {}
			return error('${file.name} checksum mismatch')
		}
		os.mv(temporary, path)!
	}
	return path
}
