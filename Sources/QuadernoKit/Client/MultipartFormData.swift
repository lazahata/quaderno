import Foundation

/// Builds `multipart/form-data` bodies for uploading PDF files to Quaderno (`PUT /documents/{id}/file`).
public struct MultipartFormData: Sendable {
    public let boundary: String

    public init(boundary: String = "QuadernoBoundary-\(UUID().uuidString)") {
        self.boundary = boundary
    }

    public var contentTypeHeader: String {
        "multipart/form-data; boundary=\(boundary)"
    }

    /// Builds the multipart body matching `dpt-rp1-py`'s `files={"file": (quote_plus(filename), fh, "rb")}`.
    public func buildFileBody(
        fieldName: String = "file",
        fileName: String,
        mimeType: String = "application/pdf",
        fileData: Data
    ) -> Data {
        let encodedFileName = QuadernoURLBuilder.quotePlus(fileName)
        var body = Data()
        body.reserveCapacity(fileData.count + 256)

        body.append(Data("--\(boundary)\r\n".utf8))
        body.append(Data("Content-Disposition: form-data; name=\"\(fieldName)\"; filename=\"\(encodedFileName)\"\r\n".utf8))
        body.append(Data("Content-Type: \(mimeType)\r\n\r\n".utf8))
        body.append(fileData)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        return body
    }
}
