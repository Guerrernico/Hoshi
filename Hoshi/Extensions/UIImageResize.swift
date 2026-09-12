//
//  UIImageResize.swift
//  Hoshi
//
//  Ported from LunaNew's UIImage.resized(to:contentMode:) — used to shrink a
//  downloaded backdrop before sampling it for the ambient background color.
//

import UIKit

extension UIImage {
    enum ResizeContentMode {
        case scaleAspectFit
        case scaleAspectFill
    }

    func resized(to size: CGSize, contentMode: ResizeContentMode = .scaleAspectFit) -> UIImage? {
        let aspectRatio = self.size.width / self.size.height
        let aspectSize: CGSize

        switch contentMode {
        case .scaleAspectFill:
            if size.width / aspectRatio > size.height {
                aspectSize = CGSize(width: size.width, height: size.width / aspectRatio)
            } else {
                aspectSize = CGSize(width: size.height * aspectRatio, height: size.height)
            }
        case .scaleAspectFit:
            if size.width / aspectRatio < size.height {
                aspectSize = CGSize(width: size.width, height: size.width / aspectRatio)
            } else {
                aspectSize = CGSize(width: size.height * aspectRatio, height: size.height)
            }
        }

        let renderer = UIGraphicsImageRenderer(size: aspectSize)
        return renderer.image { _ in
            self.draw(in: CGRect(origin: .zero, size: aspectSize))
        }
    }
}
