# Sourced, not run, by tools/vm/qa.sh and tools/run_tests_vm.sh.
#
# VM2 has a key of its own, ~/.ssh/iterm2_vm2_qa, with no passphrase, whose
# public half is authorized on VM2 only. The unattended night session of
# the Swift migration has no ssh agent, so it reaches VM2 with this key
# (docs/swift-migration/orchestration.md section 3, step 8). Other hosts,
# and VM2 when the key is missing, use the usual ssh configuration and
# agent.

VM2_QA_KEY="$HOME/.ssh/iterm2_vm2_qa"

# True when $1 is the host vm2 and the key file is readable.
uses_vm2_qa_key() {
    [[ "$1" == vm2 && -r "$VM2_QA_KEY" ]]
}
