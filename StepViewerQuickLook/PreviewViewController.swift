      

import Cocoa
import Quartz

class PreviewViewController: NSViewController, QLPreviewingController {

    override var nibName: NSNib.Name? {
        return NSNib.Name("PreviewViewController")
    }

    override func loadView() {
        super.loadView() 
    }

    /*
    func preparePreviewOfSearchableItem(identifier: String, queryString: String?) async throws {   
    }
    */

    func preparePreviewOfFile(at url: URL) async throws {   
    }

}
