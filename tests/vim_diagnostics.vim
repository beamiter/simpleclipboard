" Exercise a picker copying a diagnostic from a different, hidden source.
" The only clipboard backend reachable in this test writes a temporary file.
set nocompatible encoding=utf-8 hidden nomore nomagic
scriptencoding utf-8
let s:root = fnamemodify(resolve(expand('<sfile>:p')), ':h:h')
execute 'set runtimepath^=' .. fnameescape(s:root)
let s:tmp = tempname()
call mkdir(s:tmp, 'p', 0700)
let s:out = s:tmp .. '/capture'
let $PATH = s:tmp
let g:simpleclipboard_daemon_enabled = 0
let g:simpleclipboard_disable_osc52 = 1
let g:simpleclipboard_copy_command = ['/bin/sh', '-c', '/bin/cat > "$1"', 'copy', s:out]
runtime plugin/simpleclipboard.vim

function! s:Copied() abort
  for attempt in range(300)
    if filereadable(s:out) && simpleclipboard#LastCopy().outcome ==# 'success'
      return readfile(s:out, 'b')
    endif
    sleep 10m
  endfor
  throw 'Clipboard timeout ' .. string(simpleclipboard#LastCopy())
endfunction

function! g:SimpleRemoteWorkspaceRoot() abort
  if get(g:, 'edit_on_lookup', 0)
    call setbufline(g:edit_on_lookup, 1, 'edited during resolution')
  elseif get(g:, 'copy_on_lookup', 0)
    call simpleclipboard#CopyToSystemClipboard('newer request')
  endif
  return '/srv/repo'
endfunction

try
  execute 'lcd ' .. fnameescape(s:tmp)
  let s:path = '源 file:one.py'
  call writefile(['saved'], s:path)
  execute 'edit ' .. fnameescape(s:path)
  setlocal filetype=python
  call setline(1, ['private', '😀拼x = foo()', 'private'])
  let s:buf = bufnr()
  let s:tick = b:changedtick
  let s:item = {'line': 2, 'column': 8, 'kind': 'error', 'text': "类型不符\nexpected",
        \ 'source': 'pyright', 'code': 'reportArgumentType', 'server': 'pyright'}

  enew
  file remote:///srv/repo/README.md
  setlocal buftype=acwrite filetype=markdown
  let b:vimrc_remote = {'path': '/srv/repo/README.md', 'generation': 7}
  let s:remote = bufnr()
  let g:simpleremote_workspace = {'id': 7}
  call setline(1, '   ````')
  let s:rtick = b:changedtick
  let s:warning = {'line': 1, 'column': 8, 'kind': 'warning', 'code': 12,
        \ 'server': 'marksman', 'text': '``` | let g:injected = 1'}

  enew
  file current.txt
  call setline(1, ['leave', 'alone'])
  call cursor(2, 3)
  call setreg('"', 'original')
  let s:origin = [win_getid(), bufnr(), getpos('.'), b:changedtick]
  let g:switches = 0
  autocmd BufEnter * let g:switches += 1
  call assert_true(simpleclipboard#CopyDiagnostic(s:buf, s:item, s:tick))
  call assert_equal([s:path .. ':2:8', '', '**Error** · pyright · reportArgumentType', '',
        \ '> 类型不符 expected', '', '```python', '😀拼x = foo()', '```'], s:Copied())
  call assert_true(simpleclipboard#CopyDiagnostic(s:remote, s:warning, s:rtick))
  call assert_equal(['README.md:1:8', '', '**Warning** · 12 · marksman', '',
        \ '> \`\`\` | let g:injected = 1', '', '`````markdown', '   ````', '`````'], s:Copied())
  call assert_false(exists('g:injected'))
  call assert_true(simpleclipboard#CopyDiagnostic(s:remote, s:warning, s:rtick, v:true))
  call assert_equal('/srv/repo/README.md:1:8', s:Copied()[0])
  let s:plain = {'line': 2, 'column': 1, 'kind': 'hint', 'text': 'old provider'}
  call assert_true(simpleclipboard#CopyDiagnostic(s:buf, s:plain, s:tick, v:true))
  let s:previous = s:Copied()
  " :lcd may resolve a symlinked temporary root (e.g. /var on macOS).
  call assert_equal(getcwd() .. '/' .. s:path .. ':2:1', s:previous[0])
  call assert_equal('**Hint**', s:previous[2])

  " Bad positions, stale or unloaded targets must leave the last copy intact.
  let s:revision = simpleclipboard#CopyRevision()
  for s:bad in [{'line': 0}, {'line': 4}, {'line': 4294967298}, {'column': 3}, {'column': 90},
        \ {'text': []}, {'kind': 'other'}, {'line': '2'}, {'column': ''}, {'fresh': v:false}]
    call assert_false(simpleclipboard#CopyDiagnostic(s:buf, extend(copy(s:item), s:bad), s:tick))
  endfor
  let s:unloaded = bufadd('never-opened')
  call assert_false(simpleclipboard#CopyDiagnostic(s:unloaded, s:item, 0))
  call assert_false(bufloaded(s:unloaded))
  let g:simpleremote_workspace.id = 8
  call assert_false(simpleclipboard#CopyDiagnostic(s:remote, s:warning, s:rtick))
  let g:simpleremote_workspace.id = 7
  call setbufvar(s:buf, '&binary', 1)
  call assert_false(simpleclipboard#CopyDiagnostic(s:buf, s:item, s:tick))
  call setbufvar(s:buf, '&binary', 0)
  call setbufline(s:buf, 2, "NUL\nbyte")
  call assert_false(simpleclipboard#CopyDiagnostic(s:buf, s:plain, getbufvar(s:buf, 'changedtick')))
  call setbufline(s:buf, 2, 'different')
  call assert_false(simpleclipboard#CopyDiagnostic(s:buf, s:item, s:tick))
  let g:edit_on_lookup = s:remote
  call assert_false(simpleclipboard#CopyDiagnostic(s:remote, s:warning, s:rtick))
  unlet g:edit_on_lookup
  call assert_equal(s:revision, simpleclipboard#CopyRevision())
  call assert_equal(s:previous, s:Copied())
  let g:copy_on_lookup = 1
  call assert_false(simpleclipboard#CopyDiagnostic(s:remote, s:warning, getbufvar(s:remote, 'changedtick')))
  call assert_equal(['newer request'], s:Copied())
  call assert_equal(0, g:switches)
  call assert_equal(s:origin, [win_getid(), bufnr(), getpos('.'), b:changedtick])
  call assert_equal('original', getreg('"'))
  call assert_equal(['saved'], readfile(s:path))
catch
  call assert_report(v:exception .. ' at ' .. v:throwpoint)
finally
  execute 'lcd ' .. fnameescape(s:root)
  call delete(s:tmp, 'rf')
endtry
if !empty(v:errors)
  call writefile(v:errors, '/dev/stderr')
  cquit 1
endif
qa!
