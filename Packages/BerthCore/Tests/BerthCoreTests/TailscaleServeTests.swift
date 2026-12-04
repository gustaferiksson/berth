import BerthCore
import Foundation
import Testing

struct TailscaleServeTests {
    private func status(_ web: String) -> Data {
        Data(#"{"TCP":{"443":{"HTTPS":true}},"Web":{\#(web)}}"#.utf8)
    }

    @Test func readsTheNameOfTheSiteThatProxiesThePort() {
        let json = status(#""studio.example-tailnet.ts.net:443":{"Handlers":{"/":{"Proxy":"http://127.0.0.1:7878"}}}"#)

        #expect(TailscaleServe.address(inServeStatus: json, proxying: 7878) == "wss://studio.example-tailnet.ts.net")
    }

    @Test func keepsANonDefaultHttpsPortAndAcceptsABareTarget() {
        let json = status(#""studio.example-tailnet.ts.net:8443":{"Handlers":{"/":{"Proxy":"localhost:7878"}}}"#)

        #expect(TailscaleServe.address(inServeStatus: json, proxying: 7878) == "wss://studio.example-tailnet.ts.net:8443")
    }

    @Test func ignoresSitesThatProxyOtherPortsOrHosts() {
        let json = status(#""a.ts.net:443":{"Handlers":{"/":{"Proxy":"http://127.0.0.1:3000"}}},"b.ts.net:443":{"Handlers":{"/":{"Proxy":"http://10.0.0.5:7878"}}},"c.ts.net:443":{"Handlers":{"/":{"Text":"hi"}}}"#)

        #expect(TailscaleServe.address(inServeStatus: json, proxying: 7878) == nil)
    }

    @Test func nothingServedIsNil() {
        #expect(TailscaleServe.address(inServeStatus: Data("{}".utf8), proxying: 7878) == nil)
        #expect(TailscaleServe.address(inServeStatus: Data("not json".utf8), proxying: 7878) == nil)
    }
}
