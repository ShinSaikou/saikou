package com.shinsaikou.reader.state

import com.shinsaikou.domain.database.TransactionRunner

/** No transaction to open: the repositories it stands between are fakes or mocks. */
object ImmediateTransactionRunner : TransactionRunner {
    override suspend fun <T> inTransaction(block: suspend () -> T): T = block()
}
