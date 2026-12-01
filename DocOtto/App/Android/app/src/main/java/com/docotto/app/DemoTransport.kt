package com.docotto.app

import com.docotto.diagnostics.DmeRequest
import com.docotto.diagnostics.DmeTransport

/**
 * Simulated adapter for the Scan tab's demo. Returns synthetic UDS replies so the
 * real shared parser (DmeReader / Uds) runs without a vehicle or Bluetooth adapter.
 */
class DemoTransport : DmeTransport {
    override fun open() {
        Thread.sleep(400)
    }

    override fun request(request: DmeRequest): ByteArray {
        Thread.sleep(500)
        return when (request) {
            // 62 F1 90 + 17-character sample VIN
            DmeRequest.VIN -> bytes(0x62, 0xF1, 0x90) + DEMO_VIN.toByteArray(Charsets.US_ASCII)
            // 59 02 <status availability> then [3-byte code + status] records
            DmeRequest.PENDING_AND_CONFIRMED_FAULTS -> bytes(
                0x59, 0x02, 0xFF,
                0x12, 0x34, 0x56, 0x08, // confirmed
                0x2A, 0xBC, 0x01, 0x04, // pending
            )
        }
    }

    override fun close() = Unit

    private fun bytes(vararg values: Int) = ByteArray(values.size) { values[it].toByte() }

    companion object {
        const val DEMO_VIN = "WBA3D5C5XDEM12345"
    }
}
