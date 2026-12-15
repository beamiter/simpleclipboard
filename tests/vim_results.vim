" Optional end-to-end test. Only the clipboard transport is a fixture.
set nocompatible encoding=utf-8 hidden nomore
let s:root = fnamemodify(resolve(expand('<sfile>:p')), ':h:h')
let s:tmp = tempname()
call mkdir(s:tmp, 'p', 0700)
let s:out = s:tmp .. '/output'
let g:simpleclipboard_daemon_enabled = 0
let g:simpleclipboard_auto_copy = 0
let g:simpleclipboard_disable_osc52 = 1
let g:simpleclipboard_copy_command = ['/bin/sh', '-c', '/bin/cat > "$1"', 'copy', s:out]
let s:target = s:root .. '/../simplemarkdown/target/'
let s:release = s:target .. 'release/simplemarkdown-daemon'
let g:simplemarkdown_daemon_path = executable(s:release) ? s:release : s:target .. 'debug/simplemarkdown-daemon'
let g:simplemarkdown_auto_open = 0
for s:plugin in ['simpleclipboard', 'simplemarkdown', 'simpleeditorconfig', 'simplepreview']
  execute 'set runtimepath^=' .. fnameescape(s:root .. '/../' .. s:plugin)
  execute 'runtime plugin/' .. s:plugin .. '.vim'
endfor
function! s:Wait(expr) abort
  for i in range(500)
    if eval(a:expr) | return | endif
    sleep 10m
  endfor
  throw 'Timeout: ' .. a:expr .. ' ' .. execute('messages')
endfunction
function! s:Copy(command) abort
  call delete(s:out)
  execute a:command
  call s:Wait('filereadable(s:out) && simpleclipboard#LastCopy().outcome ==# "success"')
  return readfile(s:out, 'b')
endfunction
try
  " Keep even a failing fixture away from desktop clipboard fallback tools.
  call writefile(['#!/bin/sh', 'exec ' .. shellescape(exepath('python3')) .. ' "$@"'], s:tmp .. '/python3')
  call setfperm(s:tmp .. '/python3', 'rwx------')
  let $PATH = s:tmp
  execute 'lcd ' .. fnameescape(s:tmp)
  call writefile(['{}'], 'package.json')
  call writefile(['root=true', '[*.md]', 'indent_size=2'], '.editorconfig')
  edit 计划.md
  setlocal filetype=markdown
  call setline(1, ['# 工作', '', '- [ ] 交付🐱', '- [x] 已完成'])
  call setreg('"', 'keep')
  SimpleMarkdownTaskList
  call s:Wait('&buftype ==# "quickfix"')
  call assert_equal(['计划.md:3:3: [ ] 交付🐱  工作'], s:Copy('SimpleCopyLoclist'))
  lclose
  call cursor(3, 1)
  call assert_equal(['工作'], s:Copy('SimpleMarkdownSectionPath!'))
  call assert_equal(getline(1, '$'), s:Copy('SimpleMarkdownCopySection'))
  call setline(3, '- [ ] new')
  let s:revision = simpleclipboard#CopyRevision()
  SimpleMarkdownCopySection
  call simpleclipboard#CopyToSystemClipboard('newer clipboard request')
  call s:Wait('simplemarkdown#core#PendingCount() == 0 && simpleclipboard#LastCopy().outcome ==# "success"')
  call assert_equal(s:revision + 1, simpleclipboard#CopyRevision())
  call assert_equal(['newer clipboard request'], readfile(s:out, 'b'))
  call setline(3, '- [ ] another')
  let g:simpleclipboard_auto_copy = 1
  let g:simpleclipboard_debounce_ms = 200
  let s:revision = simpleclipboard#CopyRevision()
  SimpleMarkdownSectionPath!
  normal! yy
  call assert_equal(s:revision + 1, simpleclipboard#CopyRevision(), 'yank invalidates delayed copy immediately')
  call s:Wait('simplemarkdown#core#PendingCount() == 0')
  call s:Wait('filereadable(s:out) && readfile(s:out) ==# ["- [ ] another"]')
  call assert_equal(s:revision + 1, simpleclipboard#CopyRevision(), 'dispatch preserves revision')
  let g:simpleclipboard_auto_copy = 0
  call setreg('"', 'keep')
  SimpleEditorConfigExplain! indent_size
  call assert_match('^\.editorconfig:3:1: effective.*indent_size = 2', s:Copy('SimpleCopyLoclist')[0])
  lclose
  call simplepreview#Start(['python3', '-c', 'print("note"); print("错误: 日志")'], s:tmp)
  call s:Wait('simplepreview#Status().state ==# "exited"')
  call assert_equal(['错误: 日志'], s:Copy('SimplePreviewCopyLog 错误'))
  call assert_equal('keep', getreg('"'))
catch
  call assert_report(v:exception .. ' at ' .. v:throwpoint)
finally
  call simplemarkdown#Stop()
  call simplepreview#Stop()
  execute 'lcd ' .. fnameescape(s:root)
  call delete(s:tmp, 'rf')
endtry
if !empty(v:errors)
  call writefile(v:errors, '/dev/stderr')
  cquit
endif
qa!
