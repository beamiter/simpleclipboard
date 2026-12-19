" ============================================================================
" SimpleRemote integration and suite API tests
"
" Covers the parts of SimpleClipboard that other simple* plugins lean on:
" remote-aware :SimpleCopyPath / :SimpleCopyLocation / :SimpleCopyFormat,
" simpleclipboard#CopyText(), simpleclipboard#LastCopy() and
" simpleclipboard#PasteText() - including the deadline behind PasteText()'s
" exactly-once callback and the $WAYLAND_DISPLAY gate both route tables use.
" SimpleRemote itself is never on the runtimepath here; the buffer variables
" it would set and the one global function these paths consult are created by
" hand, so the suite passes in a checkout that has no sibling plugins at all.
"
" Nothing here is allowed to depend on the developer's machine: $PATH is
" replaced by a directory this file fills, $WAYLAND_DISPLAY is set and unset
" deliberately, and the clipboard registers are written and emptied rather
" than read - a green run means every assertion ran.
"
" Run:  vim -Nu NONE -n -i NONE -es -S tests/vim_remote.vim
" ============================================================================

set nocompatible
set nomore
set shell=/bin/sh
set shortmess+=I
" Character columns are only meaningful in a known encoding; without a vimrc
" Vim may start in latin1 and count each byte of an accented letter.
set encoding=utf-8
scriptencoding utf-8

let s:root = fnamemodify(expand('<sfile>:p'), ':h:h')
call delete(s:root .. '/tests/remote-errors.log')
let s:tmp_prefix = resolve('/tmp') .. '/simpleclipboard-vim-remote-' .. getpid()
let s:capture = s:tmp_prefix .. '-capture'
let s:fake_bin = s:tmp_prefix .. '-bin'
let s:project = s:tmp_prefix .. '-project'
let s:old_path = $PATH
let s:had_wayland = exists('$WAYLAND_DISPLAY')
let s:old_wayland = $WAYLAND_DISPLAY

call delete(s:capture)
call delete(s:fake_bin, 'rf')
call delete(s:project, 'rf')
call mkdir(s:fake_bin, 'p', 0700)
call mkdir(s:project .. '/lib', 'p', 0700)
execute 'set runtimepath^=' .. fnameescape(s:root)

" Every copy lands in a file through the custom command, so what reached the
" "system clipboard" can be read back byte for byte.  The daemon and OSC52 are
" out of the picture: this suite is about what is copied, not how.
let g:simpleclipboard_daemon_enabled = 0
let g:simpleclipboard_auto_copy = 0
let g:simpleclipboard_disable_osc52 = 1
let g:simpleclipboard_copy_command = ['tee', s:capture]
runtime plugin/simpleclipboard.vim

" ---------------------------------------------------------------- helpers ---

" Poll until Expr is true or the budget runs out.  sleep lets Vim service
" job callbacks, which is the only way asynchronous copy/paste output lands.
function! s:Wait(expr, ms) abort
  let l:ticks = a:ms / 10
  let l:i = 0
  while l:i < l:ticks
    if eval(a:expr)
      return 1
    endif
    sleep 10m
    let l:i += 1
  endwhile
  return eval(a:expr)
endfunction

" The text the last copy delivered to the fake clipboard command.  The
" pipeline reports success only once tee has exited, so waiting on that
" rather than on the file's existence never reads a half-written capture.
function! s:Copied() abort
  call assert_true(s:Wait('simpleclipboard#LastCopy().outcome ==# "success"', 2000),
        \ 'copy command never finished: ' .. string(simpleclipboard#LastCopy()))
  call assert_true(filereadable(s:capture), 'copy command never wrote its capture file')
  return filereadable(s:capture) ? join(readfile(s:capture, 'b'), "\n") : ''
endfunction

" CopyText() through the same capture, for a direct call.
function! s:CopyTextCaptured(text) abort
  call delete(s:capture)
  let l:accepted = simpleclipboard#CopyText(a:text)
  return [l:accepted, s:Copied()]
endfunction

function! s:CopyCommand(command) abort
  call delete(s:capture)
  messages clear
  execute a:command
  return s:Copied()
endfunction

function! s:LastMessage() abort
  return get(split(execute('messages'), "\n"), -1, '')
endfunction

" ------------------------------------------- remote-aware path commands ---

" A virtual-mode SimpleRemote buffer: named remote:///abs/path, buftype
" acwrite (which the filesystem check would refuse), and b:vimrc_remote
" carrying the remote path.
enew!
file remote:///srv/app/src/main.rs
setlocal buftype=acwrite
call setline(1, ['fn main() {', '    println!("héllo");', '}'])
setlocal nomodified
let b:vimrc_remote = {'path': '/srv/app/src/main.rs',
      \ 'uri': 'remote:///srv/app/src/main.rs', 'generation': 3}
call cursor(2, 1)
call search('llo')

" Without SimpleRemote loaded there is no workspace root to be relative to, so
" both forms are the absolute remote path - never a refusal, never the URI.
call assert_false(exists('*g:SimpleRemoteWorkspaceRoot'))
call assert_equal('/srv/app/src/main.rs', s:CopyCommand('SimpleCopyPath'))
call assert_match('for remote file path queued\.', s:LastMessage())
call assert_equal('/srv/app/src/main.rs', s:CopyCommand('SimpleCopyPath!'))
call assert_match('for absolute remote file path queued\.', s:LastMessage())
call assert_equal('/srv/app/src/main.rs:2:17', s:CopyCommand('SimpleCopyLocation'))
call assert_match('for remote file location queued\.', s:LastMessage())

" With a connected SimpleRemote the relative form strips the workspace root;
" the bang keeps the absolute path.  A root with a trailing slash is the same
" root.
let g:fake_workspace_root = '/srv/app'
function! g:SimpleRemoteWorkspaceRoot() abort
  return g:fake_workspace_root
endfunction
call assert_equal('src/main.rs', s:CopyCommand('SimpleCopyPath'))
call assert_equal('/srv/app/src/main.rs', s:CopyCommand('SimpleCopyPath!'))
call assert_equal('src/main.rs:2:17', s:CopyCommand('SimpleCopyLocation'))
call assert_match('for remote file location queued\.', s:LastMessage())
call assert_equal('/srv/app/src/main.rs:2:17', s:CopyCommand('SimpleCopyLocation!'))
call assert_match('for absolute remote file location queued\.', s:LastMessage())
setlocal filetype=rust
call assert_equal("src/main.rs:2\n\n```rust\n" .. getline(2) .. "\n```",
      \ s:CopyCommand('SimpleCopySnippet'))
call assert_equal("/srv/app/src/main.rs:1\n\n```rust\n" .. join(getline(1, 3), "\n") .. "\n```",
      \ s:CopyCommand('1,3SimpleCopySnippet!'))
call assert_equal('main.rs @ src/main.rs [src] 2:17',
      \ s:CopyCommand('SimpleCopyFormat {file} @ {path} [{dir}] {line}:{column}'))
call assert_match('for formatted remote file reference queued\.', s:LastMessage())
call assert_equal('/srv/app/src', s:CopyCommand('SimpleCopyFormat! {dir}'))
let g:fake_workspace_root = '/srv/app/'
call assert_equal('src/main.rs', s:CopyCommand('SimpleCopyPath'))

" A root of / strips only the leading slash; a path outside the root, or no
" root at all (SimpleRemote loaded but disconnected), stays absolute.
let g:fake_workspace_root = '/'
call assert_equal('srv/app/src/main.rs', s:CopyCommand('SimpleCopyPath'))
let g:fake_workspace_root = '/other/root'
call assert_equal('/srv/app/src/main.rs', s:CopyCommand('SimpleCopyPath'))
let g:fake_workspace_root = '/srv/app/src/main.rs'
call assert_equal('/srv/app/src/main.rs', s:CopyCommand('SimpleCopyPath'),
      \ 'a root equal to the file itself must not produce an empty path')
let g:fake_workspace_root = ''
call assert_equal('/srv/app/src/main.rs', s:CopyCommand('SimpleCopyPath'))
let g:fake_workspace_root = '/srv/app'

" The remote path is read for what it is; the relative form must not be
" reinterpreted against the local cwd, however the cwd is set.
let s:old_cwd = getcwd()
execute 'lcd ' .. fnameescape(s:project)
call assert_equal('src/main.rs', s:CopyCommand('SimpleCopyPath'))
" A list can contain remote and local targets, including unloaded files.
let s:unloaded = bufadd(s:project .. '/目录/空 格.md')
let s:locations = [{'bufnr': bufnr(), 'lnum': 2, 'col': col('.'), 'text': "检查🐱\r\n下一行"},
      \ {'text': 'context', 'valid': 0},
      \ {'bufnr': s:unloaded, 'lnum': 5, 'col': 7, 'text': 'missing'}]
call setqflist(s:locations)
call setloclist(0, [{'bufnr': bufnr(), 'lnum': 2, 'col': 18, 'vcol': 1, 'text': 'screen'},
      \ {'bufnr': s:unloaded, 'lnum': 8, 'text': 'whole line'}])
let s:original_qf = getqflist({'all': 1})
let s:original_loc = getloclist(0, {'all': 1})
call setreg('"', 'untouched')
call assert_equal("src/main.rs:2:17: 检查🐱 下一行\n目录/空 格.md:5:7: missing",
      \ s:CopyCommand('SimpleCopyQuickfix'))
call assert_equal("/srv/app/src/main.rs:2:18: screen\n" .. s:project .. '/目录/空 格.md:8: whole line',
      \ s:CopyCommand('SimpleCopyLoclist!'))
call assert_equal(s:original_qf, getqflist({'all': 1}))
call assert_equal(s:original_loc, getloclist(0, {'all': 1}))
call assert_equal('untouched', getreg('"'))
call assert_false(bufloaded(s:unloaded))
lopen
call assert_equal("src/main.rs:2:18: screen\n目录/空 格.md:8: whole line", s:CopyCommand('SimpleCopyLoclist'))
lclose
call setqflist([{'valid': 0, 'text': 'no target'}])
call setloclist(0, [])
call delete(s:capture)
SimpleCopyQuickfix
call assert_match('No usable quickfix', s:LastMessage())
SimpleCopyLoclist
call assert_match('No usable location list', s:LastMessage())
sleep 50m
call assert_false(filereadable(s:capture), 'empty lists must leave clipboard untouched')
execute 'lcd ' .. fnameescape(s:old_cwd)

" b:vimrc_remote of the wrong shape is ignored, and the buffer is then judged
" like any other: this one is acwrite and is refused.
for s:bad in ['/srv/app/src/main.rs', {}, {'path': ''}, {'path': 42}, ['/srv/app']]
  unlet! b:vimrc_remote
  let b:vimrc_remote = s:bad
  call delete(s:capture)
  messages clear
  SimpleCopyPath
  sleep 50m
  call assert_false(filereadable(s:capture),
        \ 'malformed b:vimrc_remote must not copy anything: ' .. string(s:bad))
  call assert_match('Current buffer is not a named file', s:LastMessage())
endfor
unlet! b:vimrc_remote
bwipe!

" A projected-mode buffer: an ordinary local file under the workspace mount
" whose b:simpleremote_path names the remote file.  The copied value is the
" remote path, not the mount path Vim edits.
let s:local_file = s:project .. '/lib/util.rs'
call writefile(['pub fn util() {}'], s:local_file)
execute 'edit! ' .. fnameescape(s:local_file)
let b:simpleremote_path = '/srv/app/lib/util.rs'
let b:simpleremote_workspace_id = 3
call assert_equal('lib/util.rs', s:CopyCommand('SimpleCopyPath'))
call assert_equal('/srv/app/lib/util.rs', s:CopyCommand('SimpleCopyPath!'))
call assert_equal('/srv/app/lib/util.rs:1:1', s:CopyCommand('SimpleCopyLocation!'))
call assert_equal('util.rs', s:CopyCommand('SimpleCopyFormat {file}'))

" b:simpleremote_path is stamped for one workspace generation and outlives
" it.  While a workspace with a different id is connected the buffer is a
" plain local file; the same id, an unstamped buffer, or no connected
" workspace at all keep the remote path.
let g:simpleremote_workspace = {'id': 3, 'kind': 'ssh', 'target': 'dev', 'root': '/srv/app'}
call assert_equal('lib/util.rs', s:CopyCommand('SimpleCopyPath'))
let g:simpleremote_workspace.id = 4
call assert_equal(s:local_file, s:CopyCommand('SimpleCopyPath!'))
call assert_match('for absolute file path queued\.', s:LastMessage())
unlet b:simpleremote_workspace_id
call assert_equal('/srv/app/lib/util.rs', s:CopyCommand('SimpleCopyPath!'))
let b:simpleremote_workspace_id = 4
call assert_equal('/srv/app/lib/util.rs', s:CopyCommand('SimpleCopyPath!'))
let b:simpleremote_workspace_id = 3

" A workspace dictionary of an unexpected shape must not break the copy.  Vim9
" raises E1030 when a number is compared with a string, and that error escapes
" the function it happens in, so the two ids are compared only once both are
" numbers; anything else leaves the buffer's stamp standing.
for s:bad_workspace in [{'id': 'three'}, {'id': []}, {'kind': 'ssh'}, 'ssh:dev', 7]
  let g:simpleremote_workspace = s:bad_workspace
  call assert_equal('/srv/app/lib/util.rs', s:CopyCommand('SimpleCopyPath!'),
        \ 'malformed g:simpleremote_workspace: ' .. string(s:bad_workspace))
endfor
unlet g:simpleremote_workspace
call assert_equal('/srv/app/lib/util.rs', s:CopyCommand('SimpleCopyPath!'))

" b:vimrc_remote wins over b:simpleremote_path when both are present.
let b:vimrc_remote = {'path': '/srv/app/lib/other.rs', 'uri': '', 'generation': 3}
call assert_equal('lib/other.rs', s:CopyCommand('SimpleCopyPath'))
unlet b:vimrc_remote

" Once the projection variable is gone the buffer is a plain local file again.
unlet b:simpleremote_path
call assert_equal(s:local_file, s:CopyCommand('SimpleCopyPath!'))
call assert_match('for absolute file path queued\.', s:LastMessage())
bwipe!

" A snippet copies the unsaved buffer and handles indented Markdown fences.
" Explicit ranges include whole lines. The Visual mapping only includes the
" selected characters or rectangle, even when more text is on the same line.
execute 'lcd ' .. fnameescape(s:project)
execute 'edit ' .. fnameescape('lib/笔记 one.md')
setlocal filetype=markdown
call setline(1, ['preamble', '```rust', 'ab中🐱secret', 'cd其他', '   ````', '', 'tail'])
call cursor(7, 2)
let s:position = getpos('.')
let s:tick = b:changedtick
call setreg('z', 'keep z')
call setreg('"', 'keep unnamed')
let s:registers = [getreg('"'), getreg('0'), getreg('z')]
set nomagic
call assert_equal("lib/笔记 one.md:2\n\n`````markdown\n" .. join(getline(2, 6), "\n") .. "\n`````",
      \ s:CopyCommand('2,6SimpleCopySnippet'))
set magic
call assert_equal(s:position, getpos('.'))
call assert_equal("lib/笔记 one.md:7\n\n```markdown\ntail\n```",
      \ s:CopyCommand("normal \<Plug>(SimpleCopySnippet)"))
call assert_equal("lib/笔记 one.md:3\n\n```markdown\n中🐱\n```",
      \ s:CopyCommand("normal 3G02lvl\<Plug>(SimpleCopySnippet)"))
set selection=exclusive
call assert_equal("lib/笔记 one.md:3\n\n```markdown\n中🐱\n```",
      \ s:CopyCommand("normal 3G02lv2l\<Plug>(SimpleCopySnippet)"))
set selection=inclusive
call assert_equal("lib/笔记 one.md:3\n\n```markdown\nab\ncd\n```",
      \ s:CopyCommand("normal 3G0\<C-V>jl\<Plug>(SimpleCopySnippet)"))
call assert_equal("lib/笔记 one.md:5\n\n`````markdown\n   ````\n\n`````",
      \ s:CopyCommand("normal 6G0Vk\<Plug>(SimpleCopySnippet)"))
call assert_equal("   ````\n\n", simpleclipboard#GetVisualSelection())
call assert_equal(s:registers, [getreg('"'), getreg('0'), getreg('z')])
call assert_equal(s:tick, b:changedtick)
call assert_true(&modified)
call assert_false(filereadable('lib/笔记 one.md'))
let s:revision = simpleclipboard#CopyRevision()
call simpleclipboard#CopySnippet(5, 2)
call setline(1, "embedded\nNUL")
1SimpleCopySnippet
execute "normal ggV\<Plug>(SimpleCopySnippet)"
let b:simpleremote_path = "/srv/app/line\nbreak"
2SimpleCopySnippet!
unlet b:simpleremote_path
setlocal binary
2SimpleCopySnippet
bwipe!
enew!
SimpleCopySnippet
file https://example.invalid/notes.md
SimpleCopySnippet
SimpleCopyPath!
call assert_equal(s:revision, simpleclipboard#CopyRevision(), 'invalid snippets must leave clipboard untouched')
bwipe!
execute 'lcd ' .. fnameescape(s:old_cwd)

" A non-string b:simpleremote_path is ignored rather than copied or thrown on.
enew!
let b:simpleremote_path = 17
call delete(s:capture)
messages clear
SimpleCopyPath
sleep 50m
call assert_false(filereadable(s:capture))
call assert_match('Current buffer is not a named file', s:LastMessage())
bwipe!

" A workspace-root function that throws must not break the copy: the absolute
" path is copied instead.
function! g:SimpleRemoteWorkspaceRoot() abort
  throw 'simulated SimpleRemote failure'
endfunction
enew!
let b:simpleremote_path = '/srv/app/README'
call assert_equal('/srv/app/README', s:CopyCommand('SimpleCopyPath'))
bwipe!
delfunction g:SimpleRemoteWorkspaceRoot

" ------------------------------------------------ CopyText and LastCopy ---

" Nothing has been copied through the suite API yet in this Vim; the copies
" above went through the same pipeline, so LastCopy() already describes one.
let s:last = simpleclipboard#LastCopy()
call assert_equal(['at', 'bytes', 'error', 'method', 'outcome'], sort(keys(s:last)))
call assert_equal('success', s:last.outcome)
call assert_equal('custom command', s:last.method)

" CopyText() writes the unnamed register synchronously and routes the same
" text to the clipboard; LastCopy() reports "queued" while the external
" command is still running and "success" once it has exited.
call setreg('"', 'previous')
call delete(s:capture)
call assert_true(simpleclipboard#CopyText('x'))
call assert_equal('x', getreg('"'))
let s:queued = simpleclipboard#LastCopy()
call assert_equal('queued', s:queued.outcome)
call assert_equal('custom command (queued)', s:queued.method)
call assert_equal(1, s:queued.bytes)
call assert_equal('', s:queued.error)
call assert_equal('x', s:Copied())
let s:done = simpleclipboard#LastCopy()
call assert_equal('custom command', s:done.method)
call assert_equal(1, s:done.bytes)
call assert_equal('', s:done.error)
call assert_match('^\d\{4}-\d\d-\d\d \d\d:\d\d:\d\d$', s:done.at)

" Multi-line text and UTF-8 survive both the register and the route.
call assert_equal([v:true, "α line\nsecond\n"], s:CopyTextCaptured("α line\nsecond\n"))
call assert_equal("α line\nsecond\n", getreg('"'))
call assert_equal(strlen("α line\nsecond\n"), simpleclipboard#LastCopy().bytes)

" A copy process that accepts stdin but never exits must not own the queue for
" the rest of Vim's lifetime.  The first payload wedges; the newer queued one
" exits and writes the capture after the deadline kills the stale owner.
" This deadline also covers the second job spawning sh and cat on busy CI
" hosts. The standalone timeout test below still exercises a 100 ms limit.
let g:simpleclipboard_copy_timeout_ms = 500
let g:simpleclipboard_copy_command = ['/bin/sh', '-c',
      \ 'payload=$(PATH=/usr/bin:/bin cat); if [ "$payload" = first ]; then '
      \ .. 'exec /bin/sleep 30; else printf %s "$payload" > '
      \ .. shellescape(s:capture) .. '; fi']
call simpleclipboard#Refresh()
call delete(s:capture)
call assert_true(simpleclipboard#CopyText('first'))
call assert_true(simpleclipboard#CopyText('second'))
call assert_equal('queued', simpleclipboard#LastCopy().outcome)
call assert_true(s:Wait('simpleclipboard#LastCopy().outcome ==# "success"', 3000),
      \ 'a timed-out copy backend kept the latest copy queued')
call assert_equal('second', join(readfile(s:capture, 'b'), "\n"))
let g:simpleclipboard_copy_timeout_ms = 10000
let g:simpleclipboard_copy_command = ['tee', s:capture]
call simpleclipboard#Refresh()

" When every backend fails, CopyText() still owns the register and still
" answers true - the command did start, so the copy was accepted as queued -
" and it is LastCopy() that says how it really went, with the backend's error.
let $PATH = s:fake_bin
let g:simpleclipboard_copy_timeout_ms = 100
let g:simpleclipboard_copy_command = ['/bin/sh', '-c',
      \ 'PATH=/usr/bin:/bin; cat >/dev/null; exec sleep 30']
call simpleclipboard#Refresh()
call assert_true(simpleclipboard#CopyText('wedged'))
call assert_true(s:Wait('simpleclipboard#LastCopy().outcome ==# "failed"', 3000),
      \ 'a lone timed-out copy command never reached the failure path')
call assert_match('did not exit within 100 ms', simpleclipboard#LastCopy().error)
let g:simpleclipboard_copy_timeout_ms = 10000
let g:simpleclipboard_copy_command = ['/bin/false']
call simpleclipboard#Refresh()
messages clear
call assert_true(simpleclipboard#CopyText('doomed'), 'a started command is accepted (queued)')
call assert_equal('doomed', getreg('"'))
call assert_true(s:Wait('simpleclipboard#LastCopy().outcome ==# "failed"', 2000))
let s:failed = simpleclipboard#LastCopy()
call assert_equal('failed', s:failed.method)
call assert_match('exited with status 1', s:failed.error)
call assert_equal(6, s:failed.bytes)
let g:simpleclipboard_copy_command = ['/nonexistent/simpleclipboard-copy']
call simpleclipboard#Refresh()
call assert_true(simpleclipboard#CopyText('still mine'))
call assert_equal('still mine', getreg('"'))
call assert_true(s:Wait('simpleclipboard#LastCopy().outcome ==# "failed"', 2000))
let $PATH = s:old_path
let g:simpleclipboard_copy_command = ['tee', s:capture]
call simpleclipboard#Refresh()

" ------------------------------------------------------------- PasteText ---

let s:pastes = []
function! s:OnPaste(ok, text) abort
  call add(s:pastes, [a:ok, a:text])
endfunction
function! s:PasteAndWait(...) abort
  let s:pastes = []
  call call('simpleclipboard#PasteText', [function('s:OnPaste')] + a:000)
  call assert_true(s:Wait('!empty(s:pastes)', 3000), 'PasteText never called back')
  call assert_equal(1, len(s:pastes), 'PasteText must call back exactly once')
  return get(s:pastes, 0, [v:false, 'no callback'])
endfunction

" $PATH is emptied of the real clipboard programs so that a developer's
" desktop clipboard cannot leak into an assertion, and the paste candidates
" are whatever this suite puts in s:fake_bin.  setsid is looked up while the
" real $PATH is still in place, because one case below needs it by name.
let s:setsid = executable('setsid') ? exepath('setsid') : ''
let s:python = exepath('python3')
let $PATH = s:fake_bin
if s:had_wayland
  unlet $WAYLAND_DISPLAY
endif

" A Vim built with +clipboard answers from the "+ / "* register before any
" program runs.  Which text that register happens to hold used to decide how
" much of this section ran: `has('clipboard') && getreg('+') !=# ''` took a
" one-assertion branch and skipped the program, chain, deadline and
" empty-clipboard paths entirely, so on a desktop Vim whose clipboard was not
" empty `make vim-remote` went green having proved nothing about them.  The
" register route is now driven with a known value instead of a found one, and
" then emptied so that every assertion below reaches the programs; the
" teardown puts the user's clipboard back.
let s:saved_plus = ['', 'v']
let s:saved_star = ['', 'v']
if has('clipboard_working')
  let g:simpleclipboard_paste_max_bytes = 4
  let s:saved_plus = [getreg('+'), getregtype('+')]
  let s:saved_star = [getreg('*'), getregtype('*')]
  call setreg('+', "register text\n")
  call setreg('*', 'primary text')
  " A +clipboard Vim with no reachable selection owner writes an ordinary
  " register instead; then there is no register route to test, but there is
  " also nothing to hide the programs, so say so and carry on.
  if getreg('+') ==# "register text\n" && getreg('*') ==# 'primary text'
    call assert_equal([v:true, "register text\n"], s:PasteAndWait())
    call assert_equal([v:true, 'primary text'], s:PasteAndWait('primary'))
    new
    call setline(1, '中!')
    call cursor(1, 4)
    SimpleCopyPaste
    call assert_equal(['中register text', '!'], getline(1, '$'))
    call cursor(1, 4)
    SimpleCopyPaste!
    call assert_equal(['中primary textregister text', '!'], getline(1, '$'))
    call assert_equal("register text\n", getreg('+'))
    call assert_equal('primary text', getreg('*'))
    bwipeout!
  else
    echom 'vim_remote: the clipboard registers do not keep what is written'
          \ .. ' to them; the register route was not run'
  endif
  call setreg('+', '')
  call setreg('*', '')
  " macOS aliases + and * and Vim may retain the native pasteboard when
  " setreg is given an empty string. Clear the actual pasteboard through
  " its native writer, then keep the same strict empty-register assertions.
  if has('macunix') && executable('/usr/bin/pbcopy')
    call system('/usr/bin/pbcopy', '')
    call assert_equal(0, v:shell_error, 'native pasteboard clear failed')
  endif
  " Everything below reads the paste programs, and only an empty register
  " gets that far: a clipboard that refuses to be emptied must fail loudly
  " rather than pass with the whole section unrun.
  call assert_equal('', getreg('+'), 'could not empty the "+ register')
  call assert_equal('', getreg('*'), 'could not empty the "* register')
  unlet g:simpleclipboard_paste_max_bytes
endif
" A +clipboard Vim whose register is empty still consults it first, and a
" final failure says so; every other Vim reports the program failure alone.
let s:empty_register = has('clipboard_working') ? 'the "+ register is empty and ' : ''
" The custom paste program's standard output is the answer, byte for byte:
" trailing newlines and UTF-8 included, and no register is written.
let g:simpleclipboard_paste_command = ['/bin/sh', '-c', 'printf "héllo\nworld\n"']
call setreg('"', 'untouched')
call assert_equal([v:true, "héllo\nworld\n"], s:PasteAndWait())
call assert_equal([v:true, "héllo\nworld\n"], s:PasteAndWait('clipboard'))
call assert_equal('untouched', getreg('"'))

new
call setline(1, ['中x', 'next'])
call cursor(1, 4)
let &l:undolevels = &l:undolevels
SimpleCopyPaste
call assert_true(s:Wait('line("$") == 4', 3000))
call assert_equal(['中héllo', 'world', 'x', 'next'], getline(1, '$'))
call assert_false(exists('#SimpleClipboardPaste#WinLeave'), 'remove hooks after completion')
call assert_equal('untouched', getreg('"'))
undo
call assert_equal(['中x', 'next'], getline(1, '$'))
call cursor(1, 4)
SimpleCopyPaste
call cursor(1, 1)
sleep 150m
call assert_equal(['中x', 'next'], getline(1, '$'))
let g:simpleclipboard_paste_command = ['/bin/sh', '-c', '/bin/sleep 0.06; printf late']
SimpleCopyPaste
split
close
sleep 150m
call assert_equal(['中x', 'next'], getline(1, '$'), 'visited another window')
SimpleCopyPaste
call cursor(1, 4)
doautocmd CursorMoved
call cursor(1, 1)
sleep 150m
call assert_equal(['中x', 'next'], getline(1, '$'), 'returned to same character')
SimpleCopyPaste
let g:simpleclipboard_paste_command = ['/bin/sh', '-c', 'printf newest']
SimpleCopyPaste
doautocmd CursorMoved
call assert_true(s:Wait('getline(1) ==# "newest中x"', 3000))
sleep 150m
call assert_equal(['newest中x', 'next'], getline(1, '$'), 'latest request wins')
call assert_false(exists('#SimpleClipboardPaste#CursorMoved'))
bwipeout!
new
let g:simpleclipboard_paste_command = ['/bin/sh', '-c', 'printf "后\n行"']
call setline(1, "中e\u0301尾")
call cursor(1, 4)
let &l:undolevels = &l:undolevels
SimpleCopyPasteAfter
call assert_true(s:Wait('line("$") == 2', 3000))
call assert_equal(["中e\u0301后", '行尾'], getline(1, '$'), 'keep composing marks with the base')
undo
call assert_equal(["中e\u0301尾"], getline(1, '$'))
let g:simpleclipboard_paste_command = ['/bin/sh', '-c', 'printf +']
normal! $
SimpleCopyPasteAfter
call assert_true(s:Wait('getline(1) ==# "中e\u0301尾+"', 3000), 'after a final wide character')
call setline(1, '')
SimpleCopyPasteAfter
call assert_true(s:Wait('getline(1) ==# "+"', 3000), 'empty line')
call assert_equal('untouched', getreg('"'))
bwipeout!
" The callback runs after PasteText() returns when a program is involved.
let s:pastes = []
call simpleclipboard#PasteText(function('s:OnPaste'))
call assert_equal([], s:pastes, 'a program-backed paste is asynchronous')
call assert_true(s:Wait('!empty(s:pastes)', 3000))

" Output larger than a pipe buffer arrives complete.
let g:simpleclipboard_paste_command = ['/bin/sh', '-c',
      \ 'PATH=/usr/bin:/bin; head -c 200000 /dev/zero | tr "\0" x']
let s:big = s:PasteAndWait()
call assert_equal(v:true, s:big[0])
call assert_equal(200000, strlen(s:big[1]))

" An external program's budget counts bytes, not characters. Exact limit is
" accepted; an extra byte is an error, never a successful truncated paste.
let g:simpleclipboard_paste_max_bytes = 4
let g:simpleclipboard_paste_command = ['/bin/sh', '-c', 'printf "Aé"']
call assert_equal([v:true, 'Aé'], s:PasteAndWait(), 'one byte below')
let g:simpleclipboard_paste_command = ['/bin/sh', '-c', 'printf "AéB"']
call assert_equal([v:true, 'AéB'], s:PasteAndWait(), 'exactly the byte cap')
let g:simpleclipboard_paste_command = ['/bin/sh', '-c', 'printf "AéBC"']
let s:over = s:empty_register .. 'custom paste command exceeded the 4-byte paste limit'
call assert_equal([v:false, s:over], s:PasteAndWait(), 'one byte over, exit zero')

" Use a real producer and wait for the first RAW callback before releasing
" the next write. Both chunks individually fit, and the first ends mid-UTF-8.
let s:release = s:project .. '/paste-limit-release'
let s:channel_log = s:project .. '/paste-limit-channel.log'
let s:producer = 'import os, pathlib, sys, time; '
      \ .. 'os.write(1, bytes.fromhex("41c3")); '
      \ .. 'release = pathlib.Path(sys.argv[1]); deadline = time.monotonic() + 3'
      \ .. "\nwhile not release.exists() and time.monotonic() < deadline: time.sleep(.005)"
      \ .. "\nif not release.exists(): sys.exit(5)"
      \ .. "\nos.write(1, bytes.fromhex(sys.argv[2]))"
for [s:tail, s:expected] in [['a942', [v:true, 'AéB']], ['a94243', [v:false, s:over]]]
  call delete(s:release)
  call ch_logfile(s:channel_log, 'w')
  let s:pastes = []
  let g:simpleclipboard_paste_command = [s:python, '-c', s:producer, s:release, s:tail]
  call simpleclipboard#PasteText(function('s:OnPaste'))
  call assert_true(s:Wait('join(readfile(s:channel_log), "") =~# "Invoking channel callback"', 2000),
        \ 'first output must have been dispatched before the next write')
  call assert_equal([], s:pastes, 'first chunk is not the whole answer')
  call writefile([], s:release)
  call assert_true(s:Wait('!empty(s:pastes)', 2000), 'split output did not finish')
  call assert_equal([s:expected], s:pastes, 'sum across raw chunks')
  call ch_logfile('', '')
endfor
call delete(s:release)
call delete(s:channel_log)

" Over-budget terminates an otherwise long-lived program immediately, not
" when the timeout fires. It must not consult another backend.
call writefile(['#!/bin/sh', 'printf fallback'], s:fake_bin .. '/xclip')
call setfperm(s:fake_bin .. '/xclip', 'rwx------')
let g:simpleclipboard_paste_timeout_ms = 1200
let g:simpleclipboard_paste_command = ['/bin/sh', '-c', 'printf "AéBC"; exec /bin/sleep 10']
call assert_equal([v:false, s:over], s:PasteAndWait())
sleep 50m
call assert_equal([[v:false, s:over]], s:pastes, 'later exit/close cannot callback again')
call delete(s:fake_bin .. '/xclip')
unlet g:simpleclipboard_paste_max_bytes
let g:simpleclipboard_paste_timeout_ms = 10000

" A failing program is reported with its status; a program that cannot be
" started counts as failed too.  Neither leaks partial output as success.
let g:simpleclipboard_paste_command = ['/bin/sh', '-c', 'printf partial; exit 3']
call assert_equal([v:false, s:empty_register .. 'custom paste command exited with status 3'],
      \ s:PasteAndWait())
let g:simpleclipboard_paste_command = ['/nonexistent/simpleclipboard-paste']
let s:missing = s:PasteAndWait()
call assert_equal(v:false, s:missing[0])
call assert_match('^' .. s:empty_register .. 'custom paste command exited with status', s:missing[1])

" A program that never answers is stopped at the deadline and reported as
" such; partial output is not passed off as the clipboard.
let g:simpleclipboard_paste_timeout_ms = 300
let g:simpleclipboard_paste_command = ['/bin/sh', '-c',
      \ 'PATH=/usr/bin:/bin; printf partial; exec sleep 30']
let s:started = reltime()
call assert_equal([v:false, s:empty_register .. 'custom paste command did not answer within 300 ms'],
      \ s:PasteAndWait())
call assert_true(reltimefloat(reltime(s:started)) < 2.5, 'deadline was not enforced')

" A program can handle the timeout's SIGTERM and exit successfully. That
" exit races pipe close but its partial output must still be refused once.
let g:simpleclipboard_paste_command = [s:python, '-c',
      \ 'import os, signal, sys; signal.signal(signal.SIGTERM, lambda *_: sys.exit(0)); os.write(1, b"partial"); signal.pause()']
let s:late_zero = [v:false, s:empty_register .. 'custom paste command did not answer within 300 ms']
call assert_equal(s:late_zero, s:PasteAndWait(), 'timed out despite successful exit')
sleep 550m
call assert_equal([s:late_zero], s:pastes, 'successful late exit cannot publish or callback again')

" The deadline used to be one job_stop(), which sends SIGTERM and is free to
" be ignored: a program that ignores it never ran exit_cb or close_cb, so the
" callback promised exactly once ran zero times and nothing stood behind it.
" The deadline escalates to SIGKILL, so this answers instead of hanging.
let g:simpleclipboard_paste_command = ['/bin/sh', '-c',
      \ 'PATH=/usr/bin:/bin; trap "" TERM; printf partial; exec sleep 30']
let s:started = reltime()
call assert_equal([v:false, s:empty_register .. 'custom paste command did not answer within 300 ms'],
      \ s:PasteAndWait())
call assert_true(reltimefloat(reltime(s:started)) < 2.5,
      \ 'a SIGTERM-ignoring paste program was never killed')

" And behind SIGKILL, the job is abandoned: here a grandchild in its own
" session holds the standard output open, so the pipe never closes and
" close_cb never runs however dead the direct child is.  The grandchild
" outlives s:PasteAndWait()'s budget, so without the last step this waits in
" vain rather than answering late.  setsid is the only portable way to escape
" the process group Vim signals, so where it is missing this one case is
" announced rather than silently skipped.
if s:setsid !=# ''
  let g:simpleclipboard_paste_command = ['/bin/sh', '-c',
        \ 'PATH=/usr/bin:/bin; trap "" TERM; ' .. s:setsid
        \ .. ' sleep 10 & printf partial; exec sleep 30']
  let s:started = reltime()
  call assert_equal([v:false, s:empty_register .. 'custom paste command did not answer within 300 ms'],
        \ s:PasteAndWait())
  call assert_true(reltimefloat(reltime(s:started)) < 2.5,
        \ 'a paste job whose output stayed open was never abandoned')
else
  echom 'vim_remote: setsid missing, the abandoned-paste-job case was not run'
endif
let g:simpleclipboard_paste_timeout_ms = 10000

" A failed custom program advances to the platform candidates: a fake xclip
" on $PATH answers next, with the selection it was asked for.
call writefile(['#!/bin/sh', 'printf "xclip:%s" "$2"'], s:fake_bin .. '/xclip')
call setfperm(s:fake_bin .. '/xclip', 'rwx------')
let g:simpleclipboard_paste_command = ['/bin/false']
call assert_equal([v:true, 'xclip:clipboard'], s:PasteAndWait())
call assert_equal([v:true, 'xclip:primary'], s:PasteAndWait('primary'))

" The custom command serves CLIPBOARD only; PRIMARY skips it.
let g:simpleclipboard_paste_command = ['/bin/sh', '-c', 'printf custom']
call assert_equal([v:true, 'custom'], s:PasteAndWait('clipboard'))
call assert_equal([v:true, 'xclip:primary'], s:PasteAndWait('primary'))
call delete(s:fake_bin .. '/xclip')

" With no program at all the answer depends on whether a register was
" consulted: an empty "+ register with nothing to contradict it is an empty
" clipboard, no register and no program is a failure that says what would
" be needed.  A malformed custom command is ignored, not run.
for s:no_program in [[], ['/bin/sh', '-c', '']]
  let g:simpleclipboard_paste_command = s:no_program
  let s:none = s:PasteAndWait()
  if has('clipboard_working')
    call assert_equal([v:true, ''], s:none)
  else
    call assert_equal(v:false, s:none[0])
    call assert_match('no clipboard paste backend is available', s:none[1])
  endif
endfor
call assert_match('g:simpleclipboard_paste_command must be a list of non-empty strings',
      \ join(simpleclipboard#ValidateOptions(), "\n"))

" An unknown selection is refused synchronously, whatever the environment.
let g:simpleclipboard_paste_command = []
let s:pastes = []
call simpleclipboard#PasteText(function('s:OnPaste'), 'bogus')
call assert_equal([[v:false, 'selection must be "clipboard" or "primary", not "bogus"']],
      \ s:pastes)

" :SimpleCopyStatus lists the paste programs beside the copy commands.
messages clear
SimpleCopyStatus
call assert_match('\[SimpleClipboard\] paste: ', execute('messages'))

" ------------------------------------------------- the Wayland gate ---

" wl-copy and wl-paste talk to a Wayland compositor and can do nothing
" without one, so both candidates are offered only when $WAYLAND_DISPLAY
" names a session.  The gate used to be written getenv('WAYLAND_DISPLAY')
" !=# '', and inside a compiled :def getenv() answers v:null for a variable
" that is not set: `v:null !=# ''` is true, so the gate admitted everything
" and every copy and every paste on an X11 machine with wl-clipboard
" installed forked a program that could only fail.  Both routes are read
" back from :SimpleCopyStatus, which is where a user would see the claim.
call writefile(['#!/bin/sh', 'exit 0'], s:fake_bin .. '/wl-copy')
call writefile(['#!/bin/sh', 'printf wayland'], s:fake_bin .. '/wl-paste')
call writefile(['#!/bin/sh', 'printf "xclip:%s" "$2"'], s:fake_bin .. '/xclip')
for s:program in ['wl-copy', 'wl-paste', 'xclip']
  call setfperm(s:fake_bin .. '/' .. s:program, 'rwx------')
endfor
let g:simpleclipboard_copy_command = []
let g:simpleclipboard_paste_command = []

function! s:StatusLine(label) abort
  call simpleclipboard#Refresh()
  messages clear
  SimpleCopyStatus
  for l:line in split(execute('messages'), "\n")
    if l:line =~# '^\[SimpleClipboard\] ' .. a:label
      return l:line
    endif
  endfor
  return ''
endfunction

" No Wayland session: neither program is a candidate, and the X11 one that
" can work is still found - so the absence is the gate, not a broken $PATH.
if exists('$WAYLAND_DISPLAY')
  unlet $WAYLAND_DISPLAY
endif
call assert_notmatch('wl-copy', s:StatusLine('external commands: '))
call assert_match('xclip', s:StatusLine('external commands: '))
call assert_notmatch('wl-paste', s:StatusLine('paste: '))
call assert_match('xclip', s:StatusLine('paste: '))
call assert_equal([v:true, 'xclip:clipboard'], s:PasteAndWait())

" A Wayland session: both are offered, ahead of the X11 candidate.  The copy
" line is only asked whether wl-copy is there, because WSL's clip.exe is
" found by absolute path and can sit between the two.
let $WAYLAND_DISPLAY = 'wayland-0'
call assert_match('wl-copy', s:StatusLine('external commands: '))
call assert_match('xclip', s:StatusLine('external commands: '))
call assert_match('wl-paste -> xclip', s:StatusLine('paste: '))
call assert_equal([v:true, 'wayland'], s:PasteAndWait())

" Set but empty is no session either.
let $WAYLAND_DISPLAY = ''
call assert_notmatch('wl-copy', s:StatusLine('external commands: '))
call assert_notmatch('wl-paste', s:StatusLine('paste: '))
call assert_equal([v:true, 'xclip:clipboard'], s:PasteAndWait())
unlet $WAYLAND_DISPLAY

let $PATH = s:old_path
if s:had_wayland
  let $WAYLAND_DISPLAY = s:old_wayland
endif
if has('clipboard_working')
  call setreg('+', s:saved_plus[0], s:saved_plus[1])
  call setreg('*', s:saved_star[0], s:saved_star[1])
  if has('macunix') && s:saved_star[0] ==# '' && executable('/usr/bin/pbcopy')
    call system('/usr/bin/pbcopy', '')
    call assert_equal(0, v:shell_error, 'empty native pasteboard restore failed')
  endif
endif
let g:simpleclipboard_copy_command = ['tee', s:capture]
let g:simpleclipboard_paste_command = []
call simpleclipboard#Refresh()

" ------------------------------------------------------------- teardown ---

call delete(s:capture)
call delete(s:fake_bin, 'rf')
call delete(s:project, 'rf')

if !empty(v:errors)
  for s:error in v:errors
    echom s:error
  endfor
  call writefile(v:errors, s:root .. '/tests/remote-errors.log')
  cquit
endif
qa!
