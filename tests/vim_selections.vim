" Real asynchronous copy and paste jobs. Never read or overwrite a desktop
" clipboard; restrict the available commands to a temporary directory.
set nocompatible encoding=utf-8 hidden nomore
let s:root = fnamemodify(resolve(expand('<sfile>:p')), ':h:h')
execute 'set runtimepath^=' .. fnameescape(s:root)
execute 'set runtimepath^=' .. fnameescape(s:root .. '/../simplemulti')
let s:dir = tempname()
call mkdir(s:dir, 'p', 0700)
let s:destination = s:dir .. '/output'
let s:source = s:dir .. '/input'
let g:simpleclipboard_daemon_enabled = 0
let g:simpleclipboard_daemon_autostart = 0
let g:simpleclipboard_auto_copy = 0
let g:simpleclipboard_disable_osc52 = 1
let g:simpleclipboard_copy_command = ['/bin/sh', '-c', '/bin/cat > ' .. shellescape(s:destination)]
let g:simpleclipboard_paste_command = ['/bin/sh', '-c',
      \ '/bin/sleep 0.1; /bin/cat ' .. shellescape(s:source)]
let $PATH = s:dir
let g:simplemulti_default_mappings = 0
runtime plugin/simpleclipboard.vim
runtime plugin/simplemulti.vim

function! s:Wait(condition) abort
  for i in range(250)
    if eval(a:condition) | return | endif
    sleep 10m
  endfor
  throw 'Timeout ' .. a:condition .. ' ' .. execute('messages')
endfunction

try
  call setline(1, ['abc def', '另一个'])
  let &l:undolevels = &l:undolevels
  let s:original = getline(1, '$')
  call setreg('"', 'keep')
  let s:ranges = [{'lnum': 2, 'col': 1, 'length': 9}, {'lnum': 1, 'col': 5, 'length': 3}]
  call assert_true(simplemulti#SelectRanges(s:ranges))
  SimpleCopySelections
  call s:Wait('filereadable(s:destination) && getfsize(s:destination) > 0')
  call assert_equal(['def', '另一个'], readfile(s:destination, 'b'))
  call assert_equal('keep', getreg('"'))
  call assert_equal(s:original, getline(1, '$'))
  if !has('clipboard_working')
    call delete(s:destination)
    SimpleMultiYank +
    call s:Wait('filereadable(s:destination) && getfsize(s:destination) > 0')
    call assert_equal(['def', '另一个'], readfile(s:destination, 'b'))
    call writefile(["中😀\r", "x  \r"], s:source)
    SimpleMultiPaste +
    call assert_equal(s:original, getline(1, '$'), 'asynchronous paste must not block')
    call s:Wait('empty(simplemulti#Summary())')
    call assert_equal(['abc 中😀', 'x  '], getline(1, '$'))
    call assert_equal('keep', getreg('"'))
    undo
    call assert_equal(s:original, getline(1, '$'))
    call assert_true(simplemulti#SelectRanges(s:ranges))
    call writefile(['old'], s:source)
    SimpleMultiPaste +
    SimpleMultiClear
    call assert_true(simplemulti#SelectRanges(s:ranges))
    sleep 300m
    call assert_equal(s:original, getline(1, '$'), 'a newly created session is independent')
    SimpleMultiPaste +
    normal! gh
    call assert_equal('s', mode(1), 'run with make vim-multi so Vim can enter Select mode')
    sleep 300m
    execute "normal! \<Esc>"
    call assert_equal(s:original, getline(1, '$'), 'a pending paste must respect Select mode')
    call assert_equal(2, simplemulti#Summary().count)
    SimpleMultiPaste +
    call setreg('a', 'new')
    SimpleMultiPaste a
    sleep 300m
    call assert_equal(['abc new', 'new'], getline(1, '$'), 'late read cannot overwrite a newer paste')
  endif
catch
  call assert_report(v:throwpoint .. ' ' .. v:exception .. ' ' .. execute('messages'))
finally
  call delete(s:dir, 'rf')
endtry
if !empty(v:errors)
  call writefile(v:errors, '/dev/stderr')
  cquit
endif
qa!
