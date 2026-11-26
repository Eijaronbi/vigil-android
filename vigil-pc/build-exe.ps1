Set-Location 'c:\Users\HP\Documents\OPENCODE\vigil-pc'
python -m PyInstaller VigilPC.spec --noconfirm --clean --log-level WARN 2>&1 | Out-File build-exe.log
'BUILD_EXIT' | Out-File build-exe.log -Append
