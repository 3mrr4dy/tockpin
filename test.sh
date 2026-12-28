#!/bin/zsh
set -eu
cd "${0:A:h}"
mkdir -p build
xcrun swiftc -module-cache-path build/ModuleCache -enable-bare-slash-regex Sources/Model.swift Sources/RemoteReminder.swift Sources/Interaction.swift Sources/UpdatesModel.swift Tests/ModelTests.swift Tests/UpdatesTests.swift -o build/model-tests
./build/model-tests
