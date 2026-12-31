//
//  KelEngageComplicationsBundle.swift
//  KelEngageComplications
//
//  Created by Jedi Mindtryx on 12/9/26.
//

import WidgetKit
import SwiftUI

@main
struct KelEngageComplicationsBundle: WidgetBundle {
    var body: some Widget {
        KelEngageComplications()
        ClockComplication()
        IntervalsComplication()
    }
}
