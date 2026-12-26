import SwiftUI

extension Binding where Value == Double {
    /// Goes in steps. A slider that knows its steps itself gets a dot below it for every one of them.
    func steps(of step:Double) -> Binding<Double> {
        Binding(get:{ wrappedValue },set:{ new in
            let count = (new/step).rounded()
            let next = step < 1 ? count/(1/step).rounded():count*step
            if next != wrappedValue { wrappedValue = next }
        })
    }
}
