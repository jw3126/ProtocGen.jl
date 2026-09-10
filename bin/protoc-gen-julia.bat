@echo off
REM Windows shim for protoc-gen-julia. protoc invokes this via --plugin=
REM pointing at bin\protoc-gen-julia.bat. It re-execs julia on the
REM sibling shell-script form (bin\protoc-gen-julia), which is the
REM canonical cross-platform entry; both reach ProtocGen.PluginApp.
setlocal
set "HERE=%~dp0"
julia --project="%HERE%.." --startup-file=no --color=no --compile=min -O0 "%HERE%protoc-gen-julia" %*
exit /b %ERRORLEVEL%
