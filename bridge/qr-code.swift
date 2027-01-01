// Prints the text on standard input as a QR code, two modules to a character, black on white in any theme.
import CoreImage.CIFilterBuiltins
import Foundation

let filter = CIFilter.qrCodeGenerator()
filter.message = FileHandle.standardInput.readDataToEndOfFile()
filter.correctionLevel = "L"
guard let code = filter.outputImage else {
    FileHandle.standardError.write(Data("That is too long for a QR code.\n".utf8))
    exit(1)
}

let quiet = 3
let side = Int(code.extent.width) + quiet * 2
var modules = [UInt8](repeating: 255, count: side * (side + 1))
let area = code.extent.insetBy(dx: CGFloat(-quiet), dy: CGFloat(-quiet))
let onWhite = code.composited(over: CIImage(color: .white).cropped(to: area))
CIContext(options: [.workingColorSpace: NSNull()])
    .render(onWhite, toBitmap: &modules, rowBytes: side, bounds: area, format: .R8, colorSpace: nil)

func shade(_ row: Int, _ column: Int) -> String { modules[row * side + column] < 128 ? "0;0;0" : "255;255;255" }

for row in stride(from: 0, to: side, by: 2) {
    let line = (0..<side).map { "\u{1B}[38;2;\(shade(row, $0));48;2;\(shade(row + 1, $0))m▀" }.joined()
    print(line + "\u{1B}[0m")
}
