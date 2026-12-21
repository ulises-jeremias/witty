module build

import crypto.sha256
import build_meta
import help_strings

// The build driver derives the version from git, so pin it before hashing the
// manual pages; otherwise their digests change with every commit.
fn pinned_version(page string) string {
	return page.replace('Version ${build_meta.version_string} ', 'Version 1.3.0-dev+0000000 ')
}

fn test_web_document_generators_match_witty_output() {
	cases := {
		'web-commands':    [gen_web_actions(), '207e9e6a6b41124284eb38309ab3d587814c81604658d026830110c4ce08b62b']
		'web-config':      [gen_web_config(), 'e947e08a8854a97a86f0672b81f43f18e32f8074d0992344d41ec8147c5017cf']
		'web-actions':     [gen_web_keybind_actions(), '3afb740ba6f9ce4b91b26a7202c5b7b28268a3b2cd38843617bb215177effa36']
		'man-actions':     [gen_actions(), '44414377d1a221ac0e265bf76ebb7a038c656431248c50c1962eaa5488e3290c']
		'man-config-cli':  [gen_config(true), 'e7d6141d93dd58d05b65847beef4c23bacbfc8b3f6bd22dbf4a44483a437e86a']
		'man-config':      [gen_config(false), '2862d680c65b822969635c76d9bfa5da300efe671a80877569f0b31a204cc4fe']
		'man-keybinds':    [gen_keybind_actions(), '0e038dfb0e449902bf7b0494984d09fd2e1a3e28da297ed38009385f77f132f5']
		'witty-1':       [pinned_version(witty_1()), 'ae4118db0107b657f73edcf9c1d6512bf11bece3794f1d716867e11141b3241c']
		'witty-5':       [pinned_version(witty_5()), 'b57fb11cf703b1fb2d7d7c229d0062080a9e9c23312c7a23b3f2cc71a11d0693']
		'config-help-data': [$embed_file('../configpkg/config_help.txt').to_string(), '6cd71f5b8a303c63c79561055f71de74f0102c861825325043e1cca48bb4af5f']
	}
	for name, values in cases {
		actual := sha256.sum(values[0].bytes()).hex()
		assert actual == values[1], '${name} documentation differs: ${actual}'
	}
}

fn test_manpage_generators_cover_all_translated_records() {
	actions := gen_actions()
	assert actions.contains('**`--version`**')
	assert actions.contains('**`--help`**')
	assert actions.contains('**`+new-window`**')
	assert actions.count('**`') == 15

	config_cli := gen_config(true)
	config_file := gen_config(false)
	assert config_cli.count('**`--') == help_strings.config_keys.len
	assert config_file.count('**`') == help_strings.config_keys.len
	assert config_cli.contains('**`--font-family-bold`**\n\n')
	assert config_file.contains('**`font-family-bold`**\n\n')

	keybinds := gen_keybind_actions()
	assert keybinds.count('**`') == 82
	assert keybinds.contains('**`ignore`**')
	assert keybinds.contains('**`crash`**')

	page_1 := witty_1()
	page_5 := witty_5()
	assert page_1.starts_with('% WITTY(1) Version ${build_meta.version_string}')
	assert page_1.ends_with('**witty(5)**\n')
	assert page_5.starts_with('% WITTY(5) Version ${build_meta.version_string}')
	assert page_5.ends_with('**witty(1)**\n')
}

fn test_web_config_rewrites_code_and_callout_blocks() {
	result := gen_web_config()
	assert result.contains('## `font-family-bold`\n## `font-family-italic`\n')
	assert result.contains('```\nwitty +list-fonts\n```')
	assert result.contains('<Note>\n')
	assert result.contains('</Note>\n')
	assert result.contains('<Warning>\n')
	assert result.contains('</Warning>\n')
}
