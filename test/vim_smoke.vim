" Keep shell usable when test cases deliberately replace PATH.
set shell=/bin/sh
let s:root = fnamemodify(expand('<sfile>:p'), ':h:h')
let s:tmp_prefix = resolve('/tmp') .. '/simpleclipboard-vim-smoke-' .. getpid()
let s:capture = s:tmp_prefix .. '-capture'
let s:state_home = s:tmp_prefix .. '-state'
let s:fake_bin = s:tmp_prefix .. '-bin'
let s:fake_pbcopy = s:fake_bin .. '/pbcopy'
let s:slow_fail = s:fake_bin .. '/slow-fail'
let s:ordered_copy = s:fake_bin .. '/ordered-copy'
let s:daemon_script = s:tmp_prefix .. '-daemon'
let s:daemon_log = s:tmp_prefix .. '-daemon-log'
let s:path_project = s:tmp_prefix .. '-path-project'
let s:old_path = $PATH
let s:had_state_home = exists('$XDG_STATE_HOME')
let s:old_state_home = $XDG_STATE_HOME
let s:had_ssh_connection = exists('$SSH_CONNECTION')
let s:old_ssh_connection = $SSH_CONNECTION
let s:had_ssh_client = exists('$SSH_CLIENT')
let s:old_ssh_client = $SSH_CLIENT
let s:had_ssh_tty = exists('$SSH_TTY')
let s:old_ssh_tty = $SSH_TTY

" Some Vim builds keep a 'Messages maintainer: ...' header after :messages
" clear; capture the post-clear baseline instead of assuming empty output.
messages clear
let s:empty_messages = trim(execute('messages'))

call delete(s:capture)
call delete(s:state_home, 'rf')
call delete(s:fake_bin, 'rf')
call delete(s:daemon_script)
call delete(s:daemon_log)
call delete(s:path_project, 'rf')
call mkdir(s:fake_bin, 'p', 0700)
let $XDG_STATE_HOME = s:state_home
execute 'set runtimepath^=' .. fnameescape(s:root)

let g:simpleclipboard_daemon_enabled = 0
let g:simpleclipboard_auto_copy = 1
let g:simpleclipboard_debounce_ms = 0
let g:simpleclipboard_disable_osc52 = 1
let g:simpleclipboard_copy_command = ['tee', s:capture]
let g:simpleclipboard_debug = 1
let g:simpleclipboard_debug_to_file = 1
runtime plugin/simpleclipboard.vim

call assert_equal(262144, g:simpleclipboard_auto_copy_max_bytes)
call assert_equal(1, g:simpleclipboard_daemon_autostop)

" Default debug output belongs to a private per-user state directory.
call simpleclipboard#DetectEnvironment()
let s:debug_dir = s:state_home .. '/simpleclipboard'
let s:debug_file = s:debug_dir .. '/simpleclipboard.log'
call assert_true(isdirectory(s:debug_dir))
call assert_true(filereadable(s:debug_file))
call assert_equal('rwx------', getfperm(s:debug_dir))
call assert_equal('rw-------', getfperm(s:debug_file))
let g:simpleclipboard_debug = 1
let g:simpleclipboard_debug_to_file = 1
let s:debug_dollar = s:tmp_prefix .. '-debug-$HOME.log'
call delete(s:debug_dollar)
let g:simpleclipboard_debug_file = s:debug_dollar
call simpleclipboard#Refresh()
call assert_true(filereadable(s:debug_dollar),
      \ 'g:simpleclipboard_debug_file must not go through expand()')
call assert_false(s:debug_dollar ==# expand(s:debug_dollar),
      \ 'this fixture is worthless if expand() leaves $HOME alone')
call delete(s:debug_dollar)
let g:simpleclipboard_debug_file = ''
let g:simpleclipboard_debug = 0
let g:simpleclipboard_debug_to_file = 0

call assert_equal('127.0.0.1', g:simpleclipboard_bind_addr)
call assert_equal(2, exists(':SimpleCopyVisual'))
call assert_equal(2, exists(':SimpleCopyRegister'))
call assert_equal(2, exists(':SimpleCopyClear'))
call assert_equal(2, exists(':SimpleCopyPath'))
call assert_equal(2, exists(':SimpleCopyLocation'))
call assert_equal(2, exists(':SimpleCopySnippet'))
call assert_equal(2, exists(':SimpleCopyFormat'))
call assert_equal(2, exists(':SimpleCopyStart'))
call assert_equal(2, exists(':SimpleCopyStatus'))
call assert_equal(2, exists(':SimpleCopyRefresh'))
call assert_equal('<Plug>(SimpleCopyYank)', maparg('<leader>y', 'n'))
call assert_equal('<Plug>(SimpleCopyVisual)', maparg('<leader>y', 'x'))
call assert_match('SimpleCopyPath', maparg('<Plug>(SimpleCopyPath)', 'n'))
call assert_match('SimpleCopyLocation', maparg('<Plug>(SimpleCopyLocation)', 'n'))
call assert_equal(':SimpleCopyFormat ', maparg('<Plug>(SimpleCopyFormat)', 'n'))

new
call setline(1, ['alpha beta', 'second line', 'third line'])
call setreg('0', 'keep-zero')
call setreg('z', 'keep-z')
call setreg('"', 'keep-unnamed')
let s:before_unnamed = getreg('"')
let s:before_zero = getreg('0')
execute "normal! gg0v4l\<Esc>"
call assert_equal('alpha', simpleclipboard#GetVisualSelection())
call assert_equal(s:before_unnamed, getreg('"'))
call assert_equal(s:before_zero, getreg('0'))
call assert_equal('keep-z', getreg('z'))

execute "normal! ggVj\<Esc>"
call assert_equal("alpha beta\nsecond line\n", simpleclipboard#GetVisualSelection())

call setline(1, ['abcdEF', 'abXYEF', 'ab12EF'])
execute "normal! gg0\<C-V>2j2l\<Esc>"
call assert_equal("abc\nabX\nab1", simpleclipboard#GetVisualSelection())

call setline(1, ['alpha', 'beta', 'gamma'])
call delete(s:capture)
call simpleclipboard#CopyYankedToClipboardEvent({
      \ 'operator': 'y', 'regname': '',
      \ 'regcontents': [repeat('x', g:simpleclipboard_auto_copy_max_bytes + 1)],
      \ 'regtype': 'v',
      \ })
call assert_false(filereadable(s:capture),
      \ 'the default cap skips an accidental oversized automatic yank')
normal! gg0yy
sleep 200m
call assert_true(filereadable(s:capture))
call assert_equal(0z616C7068610A, readblob(s:capture))

" The copy-command argv is runtime configuration, not a startup latch.
" Changing it after the first yank must take effect without :SimpleCopyRefresh.
let s:capture2 = s:tmp_prefix .. '-capture2'
call delete(s:capture2)
let g:simpleclipboard_copy_command = ['tee', s:capture2]
call simpleclipboard#CopyToSystemClipboard('switched-backend')
sleep 150m
call assert_true(filereadable(s:capture2),
      \ 'a new g:simpleclipboard_copy_command must be used on the next copy')
call assert_equal(['switched-backend'], readfile(s:capture2, 'b'))
let g:simpleclipboard_copy_command = ['tee', s:capture]
call delete(s:capture2)

" Automatic copy can be restricted to selected Vim registers without changing
" the historical all-registers default.  A skipped newer yank must not leave
" an older debounced copy waiting behind it.
let g:simpleclipboard_auto_copy_registers = ['unnamed']
call delete(s:capture)
normal! gg0"ayy
sleep 100m
call assert_false(filereadable(s:capture), 'named register a is outside the allow-list')

let g:simpleclipboard_debounce_ms = 200
call simpleclipboard#CopyYankedToClipboardEvent({
      \ 'operator': 'y', 'regname': '', 'regcontents': ['pending secret'],
      \ 'regtype': 'v',
      \ })
call simpleclipboard#CopyYankedToClipboardEvent({
      \ 'operator': 'y', 'regname': 'a', 'regcontents': ['excluded replacement'],
      \ 'regtype': 'v',
      \ })
sleep 300m
call assert_false(filereadable(s:capture), 'excluded newer yank cancels pending old copy')
let g:simpleclipboard_debounce_ms = 0
normal! gg0yy
sleep 150m
call assert_equal(0z616C7068610A, readblob(s:capture))

" A mixed allow-list is the same as an unusable one: ValidateOptions already
" says automatic copy is skipped, but the consumer used to honour the string
" entries and only drop the rest, so a typo next to 'unnamed' still leaked
" unnamed yanks.
let g:simpleclipboard_auto_copy_registers = ['unnamed', 1]
call assert_match('must be a list of strings', join(simpleclipboard#ValidateOptions(), "\n"))
call delete(s:capture)
call simpleclipboard#CopyYankedToClipboardEvent({
      \ 'operator': 'y', 'regname': '', 'regcontents': ['leaked'],
      \ 'regtype': 'v',
      \ })
sleep 150m
call assert_false(filereadable(s:capture),
      \ 'a malformed allow-list must fail closed, not copy the valid entries')
let g:simpleclipboard_auto_copy_registers = []

" The byte cap applies only to automatic yanks; explicit register copies keep
" their exact contents, including a linewise trailing newline.
let g:simpleclipboard_auto_copy_max_bytes = 4
call delete(s:capture)
normal! gg0yy
sleep 100m
call assert_false(filereadable(s:capture), 'oversized automatic yank is skipped')
call setreg('a', "named register\n", 'V')
SimpleCopyRegister a
sleep 150m
call assert_equal(0z6E616D65642072656769737465720A, readblob(s:capture))

" Clearing goes through the same acknowledged/fallback pipeline and is not
" mistaken for an empty source register.
SimpleCopyClear
sleep 150m
call assert_true(filereadable(s:capture))
call assert_equal(0z, readblob(s:capture))
let g:simpleclipboard_auto_copy_registers = []
let g:simpleclipboard_auto_copy_max_bytes = 0

" A quoted byte cap is a quoted number, not an unreadable value: the warning,
" :SimpleCopyStatus and the yank path must all agree on the cap in force.  The
" warning used to promise "using 4" while the consumer dropped every yank.
let g:simpleclipboard_auto_copy_max_bytes = '4'
call assert_equal(
      \ ['g:simpleclipboard_auto_copy_max_bytes must be a number, but is a string ("4"); using 4'],
      \ simpleclipboard#ValidateOptions())
messages clear
call simpleclipboard#Status()
call assert_match('automatic copy: registers=.*; max=4 bytes', execute('messages'))
call delete(s:capture)
normal! gg0yy
sleep 150m
call assert_false(filereadable(s:capture), 'a quoted cap still caps an oversized yank')
call simpleclipboard#CopyYankedToClipboardEvent({
      \ 'operator': 'y', 'regname': '', 'regcontents': ['bet'], 'regtype': 'v',
      \ })
sleep 150m
call assert_equal(['bet'], readfile(s:capture, 'b'))

" A cap that cannot be read as a number at all still fails closed, and says so.
let g:simpleclipboard_auto_copy_max_bytes = 'lots'
call assert_equal(
      \ ['g:simpleclipboard_auto_copy_max_bytes must be a number, but is a string ("lots"); '
      \ .. 'automatic copy is skipped until it is fixed'],
      \ simpleclipboard#ValidateOptions())
messages clear
call simpleclipboard#Status()
call assert_match('max=invalid (expected number)', execute('messages'))
call delete(s:capture)
call simpleclipboard#CopyYankedToClipboardEvent({
      \ 'operator': 'y', 'regname': '', 'regcontents': ['bet'], 'regtype': 'v',
      \ })
sleep 150m
call assert_false(filereadable(s:capture), 'an unreadable cap fails closed')

" A quoted "0" is readable, and this option - unlike the OSC52 limit - is not
" `positive`: zero is its documented way to say "no cap", so the fail-closed
" note must NOT appear here.  Reporting "automatic copy is skipped until it is
" fixed" would name a remedy that is not in force while the yank path goes on
" copying every byte, which is the same defect the note exists to prevent.
let g:simpleclipboard_auto_copy_max_bytes = '0'
call assert_equal(
      \ ['g:simpleclipboard_auto_copy_max_bytes must be a number, but is a string ("0"); '
      \ .. 'using 0, which applies no cap'],
      \ simpleclipboard#ValidateOptions())
messages clear
call simpleclipboard#Status()
call assert_match('automatic copy: registers=.*; max=unlimited', execute('messages'))
call delete(s:capture)
call simpleclipboard#CopyYankedToClipboardEvent({
      \ 'operator': 'y', 'regname': '', 'regcontents': ['quoted zero copies'], 'regtype': 'v',
      \ })
sleep 150m
call assert_equal(['quoted zero copies'], readfile(s:capture, 'b'))

" A quoted negative cap is no cap either: AutoCopyLimit() hands -5 to an
" enforcement that reads `bytes > 0`, so every yank is copied whole and
" :SimpleCopyStatus prints max=unlimited.  The warning has to say the same
" thing - "using -5" alone named a cap that no yank will ever meet.
let g:simpleclipboard_auto_copy_max_bytes = '-5'
call assert_equal(
      \ ['g:simpleclipboard_auto_copy_max_bytes must be a number, but is a string ("-5"); '
      \ .. 'using -5, which applies no cap'],
      \ simpleclipboard#ValidateOptions())
messages clear
call simpleclipboard#Status()
call assert_match('automatic copy: registers=.*; max=unlimited', execute('messages'))
call delete(s:capture)
call simpleclipboard#CopyYankedToClipboardEvent({
      \ 'operator': 'y', 'regname': '', 'regcontents': ['far more than five bytes'], 'regtype': 'v',
      \ })
sleep 150m
call assert_equal(['far more than five bytes'], readfile(s:capture, 'b'))
let g:simpleclipboard_auto_copy_max_bytes = 0

" Quoted debounce of zero or less is not a delay: the consumer only arms a
" timer for delay > 0, so '-5' copies immediately.  Saying "using -5" alone
" would look like a 5 ms window that does not exist.
let g:simpleclipboard_debounce_ms = '-5'
call assert_equal(
      \ ['g:simpleclipboard_debounce_ms must be a number, but is a string ("-5"); '
      \ .. 'using -5, which disables debounce'],
      \ simpleclipboard#ValidateOptions())
call assert_equal(-5, simpleclipboard#NumberOption('simpleclipboard_debounce_ms'))
call delete(s:capture)
call simpleclipboard#CopyYankedToClipboardEvent({
      \ 'operator': 'y', 'regname': '', 'regcontents': ['no wait'], 'regtype': 'v',
      \ })
sleep 50m
call assert_equal(['no wait'], readfile(s:capture, 'b'))
let g:simpleclipboard_debounce_ms = 0

" g:simpleclipboard_auto_copy is honoured per yank rather than latched when the
" plugin loaded, so disabling it immediately before yanking a credential really
" does keep that credential inside Vim.
call assert_equal(2, exists(':SimpleCopyToggle'))
call assert_equal(2, exists(':SimpleCopyPause'))
call assert_match('SimpleCopyToggle', maparg('<Plug>(SimpleCopyToggle)', 'n'))

" The handler reads v:event itself. Handing it deepcopy(v:event) evaluated the
" copy before the handler could look at the flag, so every yank paid for a full
" copy of its own regcontents even with automatic copy switched off - a cost
" that used to be exactly zero, because the autocommand was not installed then.
call assert_match('call simpleclipboard#CopyYankedToClipboardEvent()',
      \ execute('autocmd SimpleClipboardYank TextYankPost'))

call delete(s:capture)
let g:simpleclipboard_auto_copy = 0
normal! gg0yy
sleep 100m
call assert_false(filereadable(s:capture), 'disabling automatic copy takes effect at once')

messages clear
SimpleCopyToggle
call assert_equal(1, g:simpleclipboard_auto_copy)
call assert_match('Automatic clipboard copy enabled.', execute('messages'))
normal! gg0yy
sleep 150m
call assert_equal(0z616C7068610A, readblob(s:capture))
messages clear
SimpleCopyToggle
call assert_equal(0, g:simpleclipboard_auto_copy)
call assert_match('Automatic clipboard copy disabled.', execute('messages'))
SimpleCopyToggle

" A pause is bounded and self-restoring; a malformed one changes nothing.
messages clear
SimpleCopyPause 0
call assert_match('Pause seconds must be between 1 and 86400', execute('messages'))
call assert_equal(1, g:simpleclipboard_auto_copy)
messages clear
SimpleCopyPause soon
call assert_match('Usage: :SimpleCopyPause', execute('messages'))
call assert_equal(1, g:simpleclipboard_auto_copy)

call delete(s:capture)
SimpleCopyPause 1
call assert_equal(0, g:simpleclipboard_auto_copy)
normal! gg0yy
sleep 100m
call assert_false(filereadable(s:capture), 'a paused yank must not reach the clipboard')
sleep 1200m
call assert_equal(1, g:simpleclipboard_auto_copy)
normal! gg0yy
sleep 150m
call assert_equal(0z616C7068610A, readblob(s:capture))

" A quoted port is a common vimrc habit, and it used to throw E1013 out of
" DetectEnvironment(), which sits on the path of every yank, every explicit
" copy and :SimpleCopyStatus itself. Every option is now coerced at the point
" of use and reported once, so a copy still completes through the fallback.
let g:simpleclipboard_daemon_enabled = 1
let g:simpleclipboard_daemon_autostart = 0
let g:simpleclipboard_port = '1'
let g:simpleclipboard_debounce_ms = 'soon'
let g:simpleclipboard_osc52_limit = 0
messages clear
call simpleclipboard#Refresh()
let s:coerced = execute('messages')
call assert_match('g:simpleclipboard_port must be a positive number, but is a string ("1"); using 1', s:coerced)
call assert_match('g:simpleclipboard_debounce_ms must be a number, but is a string ("soon"); using the default 50', s:coerced)
call assert_match('g:simpleclipboard_osc52_limit must be a positive number, but is a number (0); OSC52 is skipped until it is fixed', s:coerced)
call delete(s:capture)
call assert_true(simpleclipboard#CopyToSystemClipboard('quoted port'))
sleep 300m
call assert_equal(['quoted port'], readfile(s:capture, 'b'))
messages clear
call simpleclipboard#Status()
let s:coerced_status = execute('messages')
call assert_match('configuration: 3 problem(s)', s:coerced_status)
call assert_match('address=127.0.0.1:1', s:coerced_status)

" An OSC52 limit nobody can read blocks the terminal write rather than quietly
" reinstating the 75000-byte default. Coercing this one to a default fails
" open: the escape sequence is the only backend whose output cannot be taken
" back, having already crossed into the terminal emulator - and under tmux or
" screen into whatever is logging the outer session.
let g:simpleclipboard_copy_command = []
let g:simpleclipboard_disable_osc52 = 0
" An installed daemon client lives in lib/, outside the isolated $PATH.
" Its asynchronous fallback would race the synchronous OSC52 assertions.
let s:limit_daemon = g:simpleclipboard_daemon_enabled
let g:simpleclipboard_daemon_enabled = 0
" "Nothing was written" only means "the limit blocked it" if the OSC52 path
" could otherwise write.  With $PATH emptied of copy commands base64 goes with
" them, so every OSC52 copy fails for that reason instead and the assertions
" below would hold for any limit at all - including one that blocks nothing.
" Keep base64 reachable, send the sequence to a file, and prove with a control
" copy that this harness really does write when the limit permits it.
let s:limit_tty = s:tmp_prefix .. '-limit-tty'
let s:limit_base64 = s:fake_bin .. '/base64'
let s:limit_osc52_ready = executable('base64')
if s:limit_osc52_ready
  call writefile(['#!/bin/sh', 'exec ' .. shellescape(exepath('base64')) .. ' "$@"'],
        \ s:limit_base64)
  call assert_equal(1, setfperm(s:limit_base64, 'rwx------'))
  let g:simpleclipboard_osc52_tty = s:limit_tty
endif
let $PATH = s:fake_bin
call simpleclipboard#Refresh()
if s:limit_osc52_ready
  let g:simpleclipboard_osc52_limit = 75000
  call delete(s:limit_tty)
  call assert_true(simpleclipboard#CopyToSystemClipboard('osc52 control'))
  call assert_equal("\x1b]52;c;b3NjNTIgY29udHJvbA==\x07",
        \ join(readfile(s:limit_tty, 'b'), "\n"))
  let g:simpleclipboard_osc52_limit = 0
endif
messages clear
call simpleclipboard#Status()
call assert_match('OSC52: blocked (invalid limit)', execute('messages'))
call delete(s:capture)
call delete(s:limit_tty)
call assert_false(simpleclipboard#CopyToSystemClipboard('unreadable osc52 limit'))
sleep 100m
call assert_false(filereadable(s:capture), 'a blocked OSC52 copy writes nothing at all')
if s:limit_osc52_ready
  call assert_false(filereadable(s:limit_tty),
        \ 'a blocked OSC52 copy emits no escape sequence either')
endif
messages clear
call simpleclipboard#Status()
call assert_match('last error: g:simpleclipboard_osc52_limit must be a positive number; OSC52 skipped',
      \ execute('messages'))

" A quoted number is a habit the accessors deliberately honour, so a quoted
" "0" is not unreadable: it is readable and non-positive, and Osc52Limit()
" blocks it exactly as it blocks the unquoted 0. The warning has to say so.
" Naming the 75000-byte default here would be the "default that is not in
" force" this reporting exists to keep out - and it would name it for the one
" backend that cannot take its output back.
let g:simpleclipboard_osc52_limit = '0'
messages clear
call simpleclipboard#Refresh()
let s:quoted_zero = execute('messages')
call assert_match('g:simpleclipboard_osc52_limit must be a positive number, but is a string ("0"); OSC52 is skipped until it is fixed',
      \ s:quoted_zero)
call assert_notmatch('using the default 75000', s:quoted_zero)
messages clear
call simpleclipboard#Status()
call assert_match('OSC52: blocked (invalid limit)', execute('messages'))
call delete(s:capture)
call delete(s:limit_tty)
call assert_false(simpleclipboard#CopyToSystemClipboard('quoted zero osc52 limit'))
sleep 100m
call assert_false(filereadable(s:capture), 'a quoted "0" blocks OSC52 as firmly as an unquoted 0')
if s:limit_osc52_ready
  call assert_false(filereadable(s:limit_tty),
        \ 'a quoted "0" emits no escape sequence either')
endif

" A quoted number that is readable and positive is honoured, and the warning
" names the value really in force rather than the note.
let g:simpleclipboard_osc52_limit = ' 12 '
messages clear
call simpleclipboard#Refresh()
call assert_match('g:simpleclipboard_osc52_limit must be a positive number, but is a string (" 12 "); using 12',
      \ execute('messages'))
let g:simpleclipboard_osc52_limit = 0

let $PATH = s:old_path
let g:simpleclipboard_daemon_enabled = s:limit_daemon
call delete(s:limit_base64)
call delete(s:limit_tty)
let g:simpleclipboard_osc52_tty = ''
let g:simpleclipboard_disable_osc52 = 1
let g:simpleclipboard_copy_command = ['tee', s:capture]
call simpleclipboard#Refresh()

" A boolean is coerced to 0/1 like any other numeric value, so the warning has
" to name the number really in force instead of a default that is not.
let g:simpleclipboard_port = v:true
messages clear
call simpleclipboard#Refresh()
call assert_match('g:simpleclipboard_port must be a positive number, but is a boolean (true); using 1',
      \ execute('messages'))
call assert_equal(1, simpleclipboard#NumberOption('simpleclipboard_port'))
messages clear
call simpleclipboard#Status()
call assert_match('address=127.0.0.1:1', execute('messages'))
let g:simpleclipboard_port = '1'

" A list of the wrong things is as unusable as a non-list: both consumers drop
" the offending entry silently.
let g:simpleclipboard_copy_command = ['tee', '']
let g:simpleclipboard_auto_copy_registers = ['unnamed', 7]
messages clear
call simpleclipboard#Refresh()
let s:element_problems = execute('messages')
call assert_match('g:simpleclipboard_copy_command must be a list of non-empty strings, but contains a string ("")', s:element_problems)
call assert_match('g:simpleclipboard_auto_copy_registers must be a list of strings, but contains a number (7)', s:element_problems)
let g:simpleclipboard_copy_command = ['tee', s:capture]
let g:simpleclipboard_auto_copy_registers = []

" A token is never echoed back, however wrong its type is.
let g:simpleclipboard_token = ['not', 'a', 'string']
messages clear
call simpleclipboard#Refresh()
let s:token_type_problem = execute('messages')
call assert_match('g:simpleclipboard_token must be a string, but is a list of', s:token_type_problem)
call assert_notmatch("\\['not', 'a', 'string'\\]",  s:token_type_problem)

" ...and :SimpleCopyStatus survives it. Comparing a list token against '' threw
" E691 out of the one command whose job is to explain a misconfiguration, so
" every line below the daemon summary - including the configuration report that
" names the bad token - was never printed.
messages clear
call simpleclipboard#Status()
let s:token_type_status = execute('messages')
call assert_match('token=invalid (must be a string)', s:token_type_status)
call assert_match('configuration: \d\+ problem(s)', s:token_type_status)
call assert_match('g:simpleclipboard_token must be a string, but is a list of', s:token_type_status)
call assert_notmatch('E691', s:token_type_status)
call assert_notmatch("\\['not', 'a', 'string'\\]",  s:token_type_status)

let g:simpleclipboard_token = ''
let g:simpleclipboard_port = 12343
let g:simpleclipboard_debounce_ms = 0
let g:simpleclipboard_osc52_limit = 75000
let g:simpleclipboard_daemon_enabled = 0
let g:simpleclipboard_daemon_autostart = 1
messages clear
call simpleclipboard#Refresh()
call assert_equal([], simpleclipboard#ValidateOptions())

" The sample validation output quoted in README.md and doc/simpleclipboard.txt
" must be text the code can really produce. Someone who grepped the docs for
" the message they had just seen found nothing, because the sample said "must
" be a number" for an option declared positive-only. Read the sample out of
" both documents and make the code reproduce it verbatim, so the next drift
" fails here instead of in a user's terminal.
let s:sample_pattern = '^g:simpleclipboard_\%(port\|debounce_ms\) must be '
let s:readme_samples = filter(readfile(s:root .. '/README.md'),
      \ 'v:val =~# s:sample_pattern')
call assert_equal(2, len(s:readme_samples), 'README.md validation sample not found')
let s:help_samples = map(readfile(s:root .. '/doc/simpleclipboard.txt'), 'trim(v:val)')
call assert_equal(s:readme_samples, filter(s:help_samples, 'v:val =~# s:sample_pattern'),
      \ 'README.md and doc/simpleclipboard.txt quote different sample output')
let g:simpleclipboard_port = '12343'
let g:simpleclipboard_debounce_ms = 'soon'
call assert_equal(s:readme_samples, simpleclipboard#ValidateOptions())
let g:simpleclipboard_port = 12343
let g:simpleclipboard_debounce_ms = 0
call simpleclipboard#Refresh()
call assert_equal([], simpleclipboard#ValidateOptions())

call delete(s:capture)
normal! gg0dd
sleep 100m
call assert_false(filereadable(s:capture), 'delete/change events must not copy')

execute "normal! gg0v2l\<Esc>"
call simpleclipboard#CopyVisualSelection()
sleep 200m
call assert_equal(0z626574, readblob(s:capture))

" External jobs are serialized so the latest request wins even when the old
" command is slower.  An explicit copy also cancels an older yank debounce.
call writefile([
      \ '#!/bin/sh',
      \ 'text=$(/bin/cat)',
      \ 'if [ "$text" = "old" ]; then /bin/sleep 0.5; fi',
      \ 'printf "%s" "$text" > ' .. shellescape(s:capture),
      \ ], s:ordered_copy)
call assert_equal(1, setfperm(s:ordered_copy, 'rwx------'))
let $PATH = s:fake_bin
let g:simpleclipboard_copy_command = [s:ordered_copy]
call simpleclipboard#Refresh()
call delete(s:capture)
call assert_true(simpleclipboard#CopyToSystemClipboard('old'))
sleep 50m
call assert_true(simpleclipboard#CopyToSystemClipboard('new'))
sleep 800m
call assert_equal(['new'], readfile(s:capture, 'b'))

let g:simpleclipboard_debounce_ms = 200
call delete(s:capture)
call simpleclipboard#CopyYankedToClipboardEvent({
      \ 'operator': 'y',
      \ 'regname': '',
      \ 'regcontents': ['debounced-old'],
      \ 'regtype': 'v',
      \ })
call assert_true(simpleclipboard#CopyToSystemClipboard('explicit-new'))
sleep 350m
call assert_equal(['explicit-new'], readfile(s:capture, 'b'))
let g:simpleclipboard_debounce_ms = 0

" A failed custom command advances to the next platform candidate.  The older
" slow callback must not advance the newly refreshed candidate generation.
call writefile(['#!/bin/sh', '/bin/sleep 1', 'exit 1'], s:slow_fail)
call assert_equal(1, setfperm(s:slow_fail, 'rwx------'))
let $PATH = s:fake_bin
let g:simpleclipboard_copy_command = [s:slow_fail]
call simpleclipboard#Refresh()
call delete(s:capture)
call assert_true(simpleclipboard#CopyToSystemClipboard('stale generation'))

call writefile(['#!/bin/sh', '/bin/cat > ' .. shellescape(s:capture)], s:fake_pbcopy)
call assert_equal(1, setfperm(s:fake_pbcopy, 'rwx------'))
let g:simpleclipboard_copy_command = ['/usr/bin/false']
call simpleclipboard#Refresh()
messages clear
call assert_true(simpleclipboard#CopyToSystemClipboard('candidate fallback'))
sleep 1300m
call assert_equal('candidate fallback', join(readfile(s:capture, 'b'), "\n"))
call simpleclipboard#Status()
let s:candidate_status = execute('messages')
call assert_match('last copy: method=pbcopy, outcome=success', s:candidate_status)
call assert_notmatch('All copy backends failed', s:candidate_status)

" Exhausting an asynchronously queued chain produces one clear final result.
call delete(s:fake_pbcopy)
let g:simpleclipboard_copy_command = ['/usr/bin/false']
call simpleclipboard#Refresh()
messages clear
call assert_true(simpleclipboard#CopyToSystemClipboard('expected failure'))
sleep 300m
let s:failure_messages = execute('messages')
call assert_match('All copy backends failed. Run :SimpleCopyStatus.', s:failure_messages)
call simpleclipboard#Status()
let s:failure_status = execute('messages')
call assert_match('external commands: custom command', s:failure_status)
call assert_match('OSC52: disabled', s:failure_status)
call assert_match('last copy: method=failed, outcome=failed', s:failure_status)

" Nobody has debug logging on before the copy that goes wrong, so the failed
" backend and the route each copy took are in the transcript regardless.
call assert_equal(0, g:simpleclipboard_debug)
SimpleCopyLog
let s:transcript = join(getline(1, '$'), "\n")
bwipeout!
call assert_match('\n\d\d:\d\d:\d\d custom command exited with status 1', s:transcript)
call assert_match('All copy backends failed', s:transcript)
call assert_match('Copy route: pbcopy (', s:transcript)

" Disabled daemon routing still classifies SSH, but does no route/network probe.
let $SSH_CONNECTION = '203.0.113.5 12345 203.0.113.10 22'
let g:simpleclipboard_debug = 1
let g:simpleclipboard_debug_to_file = 0
messages clear
call simpleclipboard#Refresh()
call simpleclipboard#Status()
let s:disabled_remote_status = execute('messages')
call assert_match('environment: ssh', s:disabled_remote_status)
call assert_match('address=none', s:disabled_remote_status)
call assert_match('daemon routing disabled; skipping network probes', s:disabled_remote_status)
call assert_notmatch('TCP probe', s:disabled_remote_status)
" Dropping every SSH indicator must show up on the next :SimpleCopyStatus
" without an intervening Refresh: the diagnostic command used to keep the
" latched ssh=true until caches were cleared for some other reason.
unlet $SSH_CONNECTION
unlet $SSH_CLIENT
unlet $SSH_TTY
messages clear
call simpleclipboard#Status()
call assert_notmatch('environment: ssh', execute('messages'))
if s:had_ssh_connection
  let $SSH_CONNECTION = s:old_ssh_connection
endif
if s:had_ssh_client
  let $SSH_CLIENT = s:old_ssh_client
endif
if s:had_ssh_tty
  let $SSH_TTY = s:old_ssh_tty
endif
let g:simpleclipboard_debug = 0
let $PATH = s:old_path

" Empty tokens block remote/custom daemon routing before a Ping or Set request.
let g:simpleclipboard_daemon_enabled = 1
let g:simpleclipboard_address = '198.51.100.7:12343'
let g:simpleclipboard_token = ''
call simpleclipboard#Refresh()
messages clear
call simpleclipboard#Status()
let s:token_status = execute('messages')
call assert_match('daemon: blocked (configuration); address=none', s:token_status)
call assert_match('custom daemon routing requires g:simpleclipboard_token', s:token_status)
messages clear
call simpleclipboard#StartDaemon(v:true)
call assert_match('custom daemon routing requires g:simpleclipboard_token; daemon start refused', execute('messages'))

" Token limits match the daemon: 4096 UTF-8 bytes route normally, 4097 are
" rejected before a network probe or process start.
let g:simpleclipboard_address = '127.0.0.1:1'
let g:simpleclipboard_token = repeat('x', 4096)
call simpleclipboard#Refresh()
messages clear
call simpleclipboard#Status()
let s:max_token_status = execute('messages')
call assert_match('daemon route error: none', s:max_token_status)
call assert_notmatch('exceeds 4096', s:max_token_status)

let g:simpleclipboard_token = repeat('x', 4097)
call simpleclipboard#Refresh()
messages clear
call simpleclipboard#Status()
let s:oversized_token_status = execute('messages')
call assert_match('daemon: blocked (configuration); address=none', s:oversized_token_status)
call assert_match('g:simpleclipboard_token exceeds 4096 UTF-8 bytes', s:oversized_token_status)
messages clear
call simpleclipboard#StartDaemon(v:true)
call assert_match('exceeds 4096 UTF-8 bytes; daemon start refused', execute('messages'))

" The complete IPv4 127/8 range is loopback, matching Rust's exposure check.
" 'magic' controls interactive search syntax, not host parsing or quoted
" numeric options.  Under 'nomagic', split(host, '\\.') used to split on every
" character and reject a safe loopback route.
set nomagic
let g:simpleclipboard_address = ''
let g:simpleclipboard_bind_addr = '127.0.0.2'
let g:simpleclipboard_port = '12343'
let g:simpleclipboard_token = ''
call assert_equal(12343, simpleclipboard#NumberOption('simpleclipboard_port'))
call simpleclipboard#Refresh()
messages clear
call simpleclipboard#Status()
let s:loopback_status = execute('messages')
call assert_match('address=127.0.0.2:12343', s:loopback_status)
call assert_match('daemon route error: none', s:loopback_status)
set magic

let g:simpleclipboard_address = ''
let g:simpleclipboard_bind_addr = '127.0.0.1'
let g:simpleclipboard_port = 12343
let g:simpleclipboard_token = ''
let g:simpleclipboard_daemon_enabled = 0
call simpleclipboard#Refresh()

" Refresh owns the full stop/re-detect/restart cycle even with autostart off.
call writefile([
      \ '#!/bin/sh',
      \ '/bin/echo "$SIMPLECLIPBOARD_ADDR|$SIMPLECLIPBOARD_TOKEN" >> ' .. shellescape(s:daemon_log),
      \ 'trap "exit 0" TERM INT HUP',
      \ 'while :; do /bin/sleep 1; done',
      \ ], s:daemon_script)
call assert_equal(1, setfperm(s:daemon_script, 'rwx------'))
let s:first_port = 24000 + (getpid() % 10000)
let s:second_port = s:first_port + 1
let g:simpleclipboard_daemon_enabled = 1
let g:simpleclipboard_daemon_autostart = 0
let g:simpleclipboard_daemon_path = s:daemon_script
let g:simpleclipboard_port = s:first_port
let g:simpleclipboard_token = 'first-token'
call simpleclipboard#Refresh()
try
  call simpleclipboard#StartDaemon(v:true)
  call assert_equal(['127.0.0.1:' .. s:first_port .. '|first-token'], readfile(s:daemon_log))

  let g:simpleclipboard_port = s:second_port
  let g:simpleclipboard_token = 'second-token'
  call simpleclipboard#Refresh()
  call assert_equal([
        \ '127.0.0.1:' .. s:first_port .. '|first-token',
        \ '127.0.0.1:' .. s:second_port .. '|second-token',
        \ ], readfile(s:daemon_log))

  messages clear
  call simpleclipboard#StopDaemon(v:true)
  call assert_match('Stopped daemon owned by this Vim instance.', execute('messages'))
  messages clear
  call simpleclipboard#StopDaemon(v:false)
  call assert_equal(s:empty_messages, trim(execute('messages')))
  call simpleclipboard#StopDaemon(v:true)
  call assert_match('No daemon owned by this Vim instance is running.', execute('messages'))
finally
  call simpleclipboard#StopDaemon(v:false)
endtry

" A daemon that ignores SIGTERM used to survive :SimpleCopyStop: StopOwnedDaemon
" sent TERM, waited 2.5s, then gave up, so VimLeave + autostop=1 leaked the
" process.  SIGKILL is the same last step the paste deadline already takes.
let s:stubborn_script = s:tmp_prefix .. '-stubborn-daemon'
let s:stubborn_pidfile = s:tmp_prefix .. '-stubborn-pid'
call writefile([
      \ '#!/bin/sh',
      \ 'trap "" TERM INT HUP',
      \ 'echo $$ > ' .. shellescape(s:stubborn_pidfile),
      \ 'while :; do /bin/sleep 1; done',
      \ ], s:stubborn_script)
call assert_equal(1, setfperm(s:stubborn_script, 'rwx------'))
let g:simpleclipboard_daemon_enabled = 1
let g:simpleclipboard_daemon_autostart = 0
let g:simpleclipboard_daemon_path = s:stubborn_script
let g:simpleclipboard_port = s:first_port + 5
call simpleclipboard#Refresh()
try
  call delete(s:stubborn_pidfile)
  call simpleclipboard#StartDaemon(v:true)
  let s:got_pid = 0
  for s:attempt in range(50)
    if filereadable(s:stubborn_pidfile)
      let s:got_pid = str2nr(readfile(s:stubborn_pidfile)[0], 10)
      break
    endif
    sleep 20m
  endfor
  call assert_true(s:got_pid > 0, 'stubborn daemon never wrote its pid')
  messages clear
  call simpleclipboard#StopDaemon(v:true)
  call assert_match('Stopped daemon owned by this Vim instance.', execute('messages'))
  call assert_false(filereadable('/proc/' .. s:got_pid .. '/stat'),
        \ 'a TERM-ignoring daemon must not survive StopDaemon')
finally
  call simpleclipboard#StopDaemon(v:false)
  call delete(s:stubborn_script)
  call delete(s:stubborn_pidfile)
  let g:simpleclipboard_daemon_path = s:daemon_script
endtry

" Another Vim, or a systemd unit, may already own the address. Forking then can
" only lose the bind, and with the daemon's stderr discarded the user sees
" nothing but a slow yank. The VimEnter autostart shape - StartDaemon(false,
" false) - used to skip the reachability probe entirely.
if executable('python3')
  let s:listener_port = s:first_port + 2
  let s:listener_script = s:fake_bin .. '/listener.py'
  call writefile([
        \ 'import socket, sys, time',
        \ 'server = socket.socket()',
        \ 'server.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)',
        \ 'server.bind(("127.0.0.1", int(sys.argv[1])))',
        \ 'server.listen(16)',
        \ 'connections = []',
        \ 'while True: connections.append(server.accept()[0])',
        \ ], s:listener_script)
  let s:listener = job_start(['python3', s:listener_script, string(s:listener_port)])
  let s:listening = 0
  for s:attempt in range(50)
    try
      let s:probe = ch_open('127.0.0.1:' .. s:listener_port, {'waittime': 100, 'mode': 'raw'})
      if ch_status(s:probe) ==# 'open'
        call ch_close(s:probe)
        let s:listening = 1
        break
      endif
    catch
    endtry
    sleep 20m
  endfor
  call assert_true(s:listening, 'the test listener never came up')

  let g:simpleclipboard_port = s:listener_port
  call simpleclipboard#Refresh()
  call delete(s:daemon_log)
  messages clear
  call simpleclipboard#StartDaemon(v:true, v:false)
  call assert_match('Another process already owns the daemon address', execute('messages'))
  " job_start() returns long before the forked shell has run its first command,
  " so reading the log the instant it returns wins a race and would pass just
  " as happily against a build that does fork. Give the fork a real chance to
  " show up - breaking out the moment it does, so a regression fails fast
  " instead of costing the whole budget - and only then assert it never did.
  for s:attempt in range(50)
    if filereadable(s:daemon_log)
      break
    endif
    sleep 20m
  endfor
  call assert_false(filereadable(s:daemon_log),
        \ 'an occupied daemon address must not be forked onto')
  call simpleclipboard#StopDaemon(v:false)
  call job_stop(s:listener, 'kill')
  for s:attempt in range(100)
    if job_status(s:listener) !=# 'run'
      break
    endif
    sleep 10m
  endfor
  call assert_equal('dead', job_status(s:listener))
  call delete(s:listener_script)
endif

" A copy-triggered lazy start must wait for daemon readiness before retrying.
" This deliberately non-listening daemon makes the bounded readiness wait
" observable without relying on a desktop clipboard being available in CI.
let g:simpleclipboard_daemon_autostart = 1
let g:simpleclipboard_daemon_async = 0
let g:simpleclipboard_port = s:first_port + 3
let g:simpleclipboard_copy_command = []
let $PATH = s:fake_bin
call simpleclipboard#Refresh()
messages clear
call simpleclipboard#Status()
if execute('messages') =~# 'environment: local'
  let s:lazy_started_at = reltime()
  call assert_false(simpleclipboard#CopyToSystemClipboard('lazy-start readiness'))
  let s:lazy_elapsed = reltimefloat(reltime(s:lazy_started_at))
  call assert_true(s:lazy_elapsed >= 0.25,
        \ 'lazy daemon start returned before its bounded readiness wait')
  call simpleclipboard#StopDaemon(v:false)
endif
let $PATH = s:old_path
let g:simpleclipboard_daemon_async = 1

let g:simpleclipboard_daemon_enabled = 0
let g:simpleclipboard_daemon_path = ''
let g:simpleclipboard_port = 12343
let g:simpleclipboard_token = ''
messages clear
call simpleclipboard#StartDaemon(v:false)
call assert_equal(s:empty_messages, trim(execute('messages')))
call simpleclipboard#StartDaemon(v:true)
call assert_match('Daemon backend is disabled.', execute('messages'))
call simpleclipboard#Refresh()

" File path/location copies keep spaces and UTF-8 exact, default to the
" effective cwd, and use 1-based character columns. Bang selects absolute
" paths without bypassing the existing asynchronous copy pipeline.
let g:simpleclipboard_copy_command = ['tee', s:capture]
call simpleclipboard#Refresh()
let s:path_cwd = getcwd()
let s:path_subdir = s:path_project .. '/sub dir'
let s:path_file = s:path_subdir .. '/名字.rs'
call mkdir(s:path_subdir, 'p', 0700)
call writefile(['zero', 'α beta'], s:path_file)
execute 'edit! ' .. fnameescape(s:path_file)
execute 'lcd ' .. fnameescape(s:path_project)
call cursor(2, 1)
call search('beta')

SimpleCopyPath
sleep 150m
call assert_equal('sub dir/名字.rs', join(readfile(s:capture, 'b'), "\n"))
SimpleCopyPath!
sleep 150m
call assert_equal(s:path_file, join(readfile(s:capture, 'b'), "\n"))
SimpleCopyLocation
sleep 150m
call assert_equal('sub dir/名字.rs:2:3', join(readfile(s:capture, 'b'), "\n"))
SimpleCopyLocation!
sleep 150m
call assert_equal(s:path_file .. ':2:3', join(readfile(s:capture, 'b'), "\n"))

" Format templates are parsed, never evaluated. Inserted path text is not
" reparsed as placeholders, and literal braces use {{ / }}.
let s:format_file = s:path_subdir .. '/名 & {line}.rs'
call writefile(['zero', 'α beta'], s:format_file)
execute 'edit! ' .. fnameescape(s:format_file)
call cursor(2, 1)
call search('beta')
execute 'SimpleCopyFormat {file} @ {path} [{dir}] {line}:{column} {{literal}}'
sleep 150m
call assert_equal('名 & {line}.rs @ sub dir/名 & {line}.rs [sub dir] 2:3 {literal}',
      \ join(readfile(s:capture, 'b'), "\n"))
SimpleCopyFormat! {path}
sleep 150m
call assert_equal(s:format_file, join(readfile(s:capture, 'b'), "\n"))

" Empty, unknown, nested, unclosed, and unmatched templates fail before the
" clipboard pipeline; the previous confirmed clipboard value stays intact.
for s:bad_format in ['', '{unknown}', '{path', '{pa{th}', '}']
  messages clear
  execute 'SimpleCopyFormat ' .. s:bad_format
  sleep 20m
  call assert_equal(s:format_file, join(readfile(s:capture, 'b'), "\n"),
        \ 'malformed format must not copy partial output: ' .. s:bad_format)
  call assert_match('Format template', execute('messages'))
endfor

execute 'lcd ' .. fnameescape(s:path_cwd)
enew!
call delete(s:capture)
messages clear
SimpleCopyPath
call assert_false(filereadable(s:capture), 'unnamed buffers must not copy a fake path')
call assert_match('Current buffer is not a named file', execute('messages'))
file clipboard-test
setlocal buftype=nofile
messages clear
SimpleCopyLocation
call assert_false(filereadable(s:capture), 'non-file buffers must not copy a fake location')
call assert_match('Current buffer is not a named file', execute('messages'))
messages clear
SimpleCopyFormat {path}
call assert_false(filereadable(s:capture), 'non-file buffers must not copy a formatted reference')
call assert_match('Current buffer is not a named file', execute('messages'))
bwipe!

call delete(s:capture)
bwipe!

" ---------------------------------------------------------------------------
" OSC52 is the only backend that works over a bare SSH session with no tunnel,
" and it was the only backend with no test at all: the suite disabled it for
" the whole run and then asserted it was disabled. Assert the bytes instead.
" ---------------------------------------------------------------------------
let s:osc52_tty = s:tmp_prefix .. '-osc52-tty'
let s:old_tmux = $TMUX
let s:old_sty = $STY
let s:old_term_env = $TERM
let $TMUX = ''
let $STY = ''
let $TERM = 'xterm-256color'
let g:simpleclipboard_disable_osc52 = 0

" A bare terminal gets one OSC 52 with the BEL terminator and the CLIPBOARD
" selection - the historical output, now pinned byte for byte.
call assert_equal("\x1b]52;c;aGVsbG8=\x07", simpleclipboard#Osc52Sequence('aGVsbG8='))

" Terminals that want the standard string terminator can ask for it.
let g:simpleclipboard_osc52_terminator = 'st'
call assert_equal("\x1b]52;c;aGVsbG8=\x1b\\", simpleclipboard#Osc52Sequence('aGVsbG8='))
let g:simpleclipboard_osc52_terminator = 'BEL'
call assert_equal("\x1b]52;c;aGVsbG8=\x07", simpleclipboard#Osc52Sequence('aGVsbG8='),
      \ 'an enumerated option is matched case-insensitively')

" PRIMARY is a separate selection; OSC 52 addresses it with 'p'.
let g:simpleclipboard_osc52_selection = 'p'
call assert_equal("\x1b]52;p;aGVsbG8=\x07", simpleclipboard#Osc52Sequence('aGVsbG8='))

" An unusable value for either falls back to the documented default and says so
" once, rather than emitting an escape sequence nobody asked for.
let g:simpleclipboard_osc52_selection = 'secondary'
let g:simpleclipboard_osc52_terminator = 'st'
let s:osc52_enum_problems = simpleclipboard#ValidateOptions()
call assert_equal(['g:simpleclipboard_osc52_selection must be one of "c", "p", '
      \ .. 'but is a string ("secondary"); using the default "c"'], s:osc52_enum_problems)
call assert_equal("\x1b]52;c;aGVsbG8=\x1b\\", simpleclipboard#Osc52Sequence('aGVsbG8='))
let g:simpleclipboard_osc52_selection = 'c'
let g:simpleclipboard_osc52_terminator = 'bel'

" tmux passthrough wraps the whole sequence and doubles every ESC in the
" payload.  BEL only has the one at the OSC start, so prefix-only escaping
" happened to work; ST is itself ESC \, and leaving that one unescaped ends
" the DCS wrapper at the terminator, so the outer terminal never sees a
" complete OSC 52.
let $TMUX = '/tmp/tmux-1000/default,1,0'
call assert_equal("\x1bPtmux;\x1b\x1b]52;c;aGVsbG8=\x07\x1b\\",
      \ simpleclipboard#Osc52Sequence('aGVsbG8='))
let g:simpleclipboard_osc52_terminator = 'st'
call assert_equal("\x1bPtmux;\x1b\x1b]52;c;aGVsbG8=\x1b\x1b\\\x1b\\",
      \ simpleclipboard#Osc52Sequence('aGVsbG8='))
let g:simpleclipboard_osc52_terminator = 'bel'
let $TMUX = ''

" screen needs a DCS envelope, and it is detected by $TERM as well as by $STY:
" a user who reattaches from a different environment has only $TERM left, and
" getting it wrong means a silently truncated clipboard rather than an error.
let $STY = '12345.pts-0.host'
call assert_equal("\x1bP\x1b]52;c;aGVsbG8=\x07\x1b\\", simpleclipboard#Osc52Sequence('aGVsbG8='))
let $STY = ''
call assert_equal("\x1b]52;c;aGVsbG8=\x07", simpleclipboard#Osc52Sequence('aGVsbG8='))
let $TERM = 'screen.xterm-256color'
call assert_equal("\x1bP\x1b]52;c;aGVsbG8=\x07\x1b\\", simpleclipboard#Osc52Sequence('aGVsbG8='))

" screen truncates a DCS string past ~768 bytes without a word, so a long
" payload is split across several envelopes. Stripping the envelopes has to
" reproduce the single OSC 52 exactly - that is what makes the split safe.
let s:long_b64 = repeat('QUJD', 700)
let s:screen_sequence = simpleclipboard#Osc52Sequence(s:long_b64)
let s:envelopes = split(s:screen_sequence, "\x1bP", 1)[1 : ]
call assert_equal(4, len(s:envelopes), 'a 2802-byte sequence needs four DCS envelopes')
let s:rebuilt = ''
for s:envelope in s:envelopes
  call assert_equal("\x1b\\", strpart(s:envelope, strlen(s:envelope) - 2),
        \ 'every DCS envelope must be terminated')
  let s:inner = strpart(s:envelope, 0, strlen(s:envelope) - 2)
  call assert_true(strlen(s:inner) <= 768, 'DCS chunk exceeds the screen limit')
  let s:rebuilt ..= s:inner
endfor
call assert_equal("\x1b]52;c;" .. s:long_b64 .. "\x07", s:rebuilt)

" ST is ESC \.  A 769-byte OSC (760 bytes of payload plus the seven-byte
" prefix and the two-byte terminator) used to put the cut at byte 768, so the
" first envelope ended on ESC and the next began with a lone backslash —
" screen then closed DCS on that ESC and forwarded a truncated clipboard.
let g:simpleclipboard_osc52_terminator = 'st'
let s:st_b64 = repeat('A', 760)
let s:st_sequence = simpleclipboard#Osc52Sequence(s:st_b64)
let s:st_envelopes = split(s:st_sequence, "\x1bP", 1)[1 : ]
let s:st_rebuilt = ''
for s:envelope in s:st_envelopes
  call assert_equal("\x1b\\", strpart(s:envelope, strlen(s:envelope) - 2),
        \ 'ST split must not land inside the terminator')
  let s:inner = strpart(s:envelope, 0, strlen(s:envelope) - 2)
  call assert_true(strlen(s:inner) <= 768, 'DCS chunk exceeds the screen limit')
  call assert_notequal("\x1b", strpart(s:inner, strlen(s:inner) - 1),
        \ 'a DCS chunk must not end on ESC; that is the start of ST')
  let s:st_rebuilt ..= s:inner
endfor
call assert_equal("\x1b]52;c;" .. s:st_b64 .. "\x1b\\", s:st_rebuilt)
let g:simpleclipboard_osc52_terminator = 'bel'
let $TERM = 'xterm-256color'

" End to end: with no copy command reachable, a copy really does emit those
" bytes, and g:simpleclipboard_osc52_tty decides where they land.
if executable('base64')
  " base64 has to stay reachable while $PATH is emptied of copy commands.
  let s:fake_base64 = s:fake_bin .. '/base64'
  call writefile(['#!/bin/sh', 'exec ' .. shellescape(exepath('base64')) .. ' "$@"'],
        \ s:fake_base64)
  call assert_equal(1, setfperm(s:fake_base64, 'rwx------'))
  let g:simpleclipboard_copy_command = []
  let g:simpleclipboard_osc52_tty = s:osc52_tty
  let $PATH = s:fake_bin
  call simpleclipboard#Refresh()
  call delete(s:osc52_tty)
  call assert_true(simpleclipboard#CopyToSystemClipboard('hello'))
  call assert_equal("\x1b]52;c;aGVsbG8=\x07", join(readfile(s:osc52_tty, 'b'), "\n"))
  messages clear
  call simpleclipboard#Status()
  call assert_match('last copy: method=OSC52, outcome=success', execute('messages'))

  " A snippet from a terminal without a desktop clipboard is one OSC52 write.
  " Capture its bytes in a fixture instead of touching the user's terminal.
  new
  file src/main.rs
  setlocal filetype=rust
  call setline(1, ['private', '// 你好'])
  call delete(s:osc52_tty)
  2SimpleCopySnippet
  call assert_equal("\x1b]52;c;c3JjL21haW4ucnM6MgoKYGBgcnVzdAovLyDkvaDlpb0KYGBg\x07",
        \ join(readfile(s:osc52_tty, 'b'), "\n"))
  bwipe!

  " expand() is a wildcard / $VAR / backtick expander.  A device whose name
  " contains $HOME is a path, not an expression: writing through expand()
  " landed the sequence in a different file (or nowhere) while :SimpleCopyStatus
  " still said OSC52 succeeded.
  let s:osc52_dollar = s:tmp_prefix .. '-osc52-$HOME'
  call delete(s:osc52_dollar)
  let g:simpleclipboard_osc52_tty = s:osc52_dollar
  call assert_true(simpleclipboard#CopyToSystemClipboard('hello'))
  call assert_true(filereadable(s:osc52_dollar),
        \ 'OSC52 tty path must not go through expand()')
  call assert_equal("\x1b]52;c;aGVsbG8=\x07", join(readfile(s:osc52_dollar, 'b'), "\n"))
  call assert_false(s:osc52_dollar ==# expand(s:osc52_dollar),
        \ 'this fixture is worthless if expand() leaves $HOME alone')
  call delete(s:osc52_dollar)
  let g:simpleclipboard_osc52_tty = s:osc52_tty

  " Oversized payloads are refused rather than silently truncated, and nothing
  " is written when they are refused.
  let g:simpleclipboard_osc52_limit = 4
  call delete(s:osc52_tty)
  call assert_false(simpleclipboard#CopyToSystemClipboard('hello'))
  call assert_false(filereadable(s:osc52_tty), 'a refused OSC52 copy writes nothing')
  messages clear
  call simpleclipboard#Status()
  call assert_match('last error: OSC52 refused 5 bytes (limit 4)', execute('messages'))

  " Opting in to truncation must still cut on a character boundary: 'α' is two
  " bytes, so a 3-byte budget keeps one character and not one and a half.
  let g:simpleclipboard_osc52_truncate = 1
  let g:simpleclipboard_osc52_limit = 3
  call delete(s:osc52_tty)
  call assert_true(simpleclipboard#CopyToSystemClipboard('αβ'))
  call assert_equal("\x1b]52;c;zrE=\x07", join(readfile(s:osc52_tty, 'b'), "\n"))
  let g:simpleclipboard_osc52_truncate = 0
  let g:simpleclipboard_osc52_limit = 75000

  " A device that cannot be written fails visibly instead of reporting success.
  let g:simpleclipboard_osc52_tty = s:fake_bin .. '/missing-dir/tty'
  call assert_false(simpleclipboard#CopyToSystemClipboard('hello'))
  messages clear
  call simpleclipboard#Status()
  call assert_match('last error: could not write OSC52 to .*missing-dir/tty', execute('messages'))

  let $PATH = s:old_path
  call delete(s:fake_base64)
  call delete(s:osc52_tty)
endif

let g:simpleclipboard_osc52_tty = ''
let g:simpleclipboard_disable_osc52 = 1
let g:simpleclipboard_copy_command = ['tee', s:capture]
let $TMUX = s:old_tmux
let $STY = s:old_sty
let $TERM = s:old_term_env
call simpleclipboard#Refresh()

silent help simpleclipboard
call assert_equal('help', &buftype)
bwipe!

let $PATH = s:old_path
if s:had_state_home
  let $XDG_STATE_HOME = s:old_state_home
else
  unlet $XDG_STATE_HOME
endif
if s:had_ssh_connection
  let $SSH_CONNECTION = s:old_ssh_connection
else
  silent! unlet $SSH_CONNECTION
endif
if s:had_ssh_client
  let $SSH_CLIENT = s:old_ssh_client
else
  silent! unlet $SSH_CLIENT
endif
if s:had_ssh_tty
  let $SSH_TTY = s:old_ssh_tty
else
  silent! unlet $SSH_TTY
endif
call delete(s:capture)
call delete(s:state_home, 'rf')
call delete(s:fake_bin, 'rf')
call delete(s:daemon_script)
call delete(s:daemon_log)
call delete(s:path_project, 'rf')

if !empty(v:errors)
  for error in v:errors
    echom error
  endfor
  cquit
endif
qa!
