// swift-tools-version:5.9
// 어나더 스페이스 자동 검사 (0.5.88): 화면·비전프로 없이 도는 앱 코드(공간·방 사각형·탐험 배치·벽 맞추기·그물 모으기·공유 형식)를
// 앱 파일 그대로(app_files.txt — CI 가 Sources/ASCore/_app/ 에 복사) 컴파일해, 무작위로 많이 만든 집·편집·그물로 검사함.
// 실패하면 TestFlight 빌드를 하지 않음 (.github/workflows/checks.yml 의 spec 일)
import PackageDescription

let package = Package(
    name: "ASSpec",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "ASCore", path: "Sources/ASCore"),
        .testTarget(name: "ASCoreTests", dependencies: ["ASCore"], path: "Tests/ASCoreTests"),
    ]
)
