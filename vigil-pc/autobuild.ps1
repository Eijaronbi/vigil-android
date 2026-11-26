Set-Location 'c:\Users\HP\Documents\OPENCODE\vigil-pc'
pip install playwright rapidocr-onnxruntime 2>&1 | Out-File autobuild.log
python -m playwright install chromium --only-shell 2>&1 | Out-File autobuild.log -Append
'DONE' | Out-File autobuild.log -Append
