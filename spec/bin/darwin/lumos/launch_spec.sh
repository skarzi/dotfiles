# shellcheck shell=bash
Include "${SHELLSPEC_PROJECT_ROOT}/bin/darwin/lumos.sh"
Include "${SHELLSPEC_PROJECT_ROOT}/spec/bin/darwin/lumos/spec_helper.sh"

Describe 'launch'
  BeforeEach 'setup_test_environment'
  AfterEach 'teardown_test_environment'

  It 'keeps the state private (directory 700, file 600) even with umask 022'
    umask 022
    launch_and_show_permissions() {
      launch timed $((LUMOS_FAKE_NOW + 60)) "-i"
      ls -ld "${XDG_STATE_HOME}/lumos" "$(state_file)" | cut -c1-10
    }

    When call launch_and_show_permissions

    The status should be success
    The line 1 of output should eq 'drwx------'
    The line 2 of output should eq '-rw-------'
  End

  Describe 'timed session that ends immediately'
    Parameters
      0
      5
    End

    It "refuses an expiry $1 seconds before now and touches nothing"
      spawn_fake_process
      write_session_state "${LUMOS_FAKE_PID} timed $((LUMOS_FAKE_NOW + 600)) -i"
      mock_kill
      launch_and_show_state_launches_and_kills() {
        local status=0
        launch timed $((LUMOS_FAKE_NOW - $1)) "-i" || status=$?
        head -n 1 "$(state_file)"
        cat "${LUMOS_CAFFEINATE_LOG}" 2> /dev/null || true
        kill_log
        return "${status}"
      }

      When call launch_and_show_state_launches_and_kills "$1"

      The status should be failure
      The stderr should eq 'lumos: The session would end immediately.'
      The lines of output should eq 1
      The line 1 of output should eq "${LUMOS_FAKE_PID} timed $((LUMOS_FAKE_NOW + 600)) -i"
    End
  End

  It 'removes the lock after a successful launch'
    launch_and_report_lock() {
      launch timed $((LUMOS_FAKE_NOW + 60)) "-i"
      report_lock
    }

    When call launch_and_report_lock

    The status should be success
    The output should eq 'lock=absent'
  End

  It 'ignores a stale directory from the former lock implementation'
    mkdir -p "$(state_file).lock"

    When call launch timed $((LUMOS_FAKE_NOW + 60)) "-i"

    The status should be success
    The path "$(state_file)" should be file
  End

  It 'rejects a timed session whose deadline passes while waiting for the lock'
    mkdir -p "$(dirname "$(state_file)")"
    export LUMOS_FAKE_NOW_FILE="${LUMOS_TEST_DIRECTORY}/now"
    echo "${LUMOS_FAKE_NOW}" > "${LUMOS_FAKE_NOW_FILE}"
    lock_function="$(declare -f acquire_lock)"
    eval "acquire_real_lock${lock_function#acquire_lock}"
    (
      acquire_real_lock
      touch "${LUMOS_TEST_DIRECTORY}/lock-ready"
      for _ in {1..100}; do
        [[ ! -e "${LUMOS_TEST_DIRECTORY}/contender-ready" ]] || break
        sleep 0.01
      done
      [[ -e "${LUMOS_TEST_DIRECTORY}/contender-ready" ]] || exit 1
      echo $((LUMOS_FAKE_NOW + 2)) > "${LUMOS_FAKE_NOW_FILE}"
      release_lock
    ) &
    while [[ ! -e "${LUMOS_TEST_DIRECTORY}/lock-ready" ]]; do sleep 0.01; done
    acquire_lock() {
      touch "${LUMOS_TEST_DIRECTORY}/contender-ready"
      acquire_real_lock
    }
    launch_after_deadline() {
      local status=0
      launch timed $((LUMOS_FAKE_NOW + 1)) "-i" || status=$?
      report_lock
      return "${status}"
    }

    When call launch_after_deadline

    The status should be failure
    The stderr should eq 'lumos: The session would end immediately.'
    The output should eq 'lock=absent'
    The path "${LUMOS_CAFFEINATE_LOG}" should not be exist
  End

  It 'fails when the state directory cannot be created and leaves no lock'
    mkdir -p "${XDG_STATE_HOME}"
    : > "${XDG_STATE_HOME}/lumos"
    launch_failing_and_report_lock() {
      local status=0
      launch timed $((LUMOS_FAKE_NOW + 60)) "-i" || status=$?
      [[ -e "$(state_file).flock" ]] && echo 'lock=present' || echo 'lock=absent'
      return "${status}"
    }

    When call launch_failing_and_report_lock

    The status should be failure
    The stderr should include 'lumos: Cannot create the state directory.'
    The output should eq 'lock=absent'
  End

  It 'fails before launching when the state directory cannot be locked'
    mkdir -p "${XDG_STATE_HOME}/lumos"
    chmod 500 "${XDG_STATE_HOME}/lumos"
    launch_with_unwritable_state_and_report() {
      local status=0
      launch timed $((LUMOS_FAKE_NOW + 60)) "-i" || status=$?
      [[ -e "$(state_file).flock" ]] && echo 'lock=present' || echo 'lock=absent'
      return "${status}"
    }

    When call launch_with_unwritable_state_and_report

    The status should be failure
    The stderr should include 'lumos: Cannot acquire the session lock.'
    The output should eq 'lock=absent'
  End

  launch_with_blocked_write_and_show_kill_log() {
    local status=0
    launch timed $((LUMOS_FAKE_NOW + 60)) "-i" || status=$?
    kill_log
    report_lock
    return "${status}"
  }

  It 'leaves a two-line predecessor unchanged when the successor rename fails'
    export LUMOS_FAKE_PID=999999
    old_record="999999 timed $((LUMOS_FAKE_NOW + 300)) -i"$'\n'start
    write_session_state "${old_record}"
    use_live_caffeinate
    mock_kill
    mv() { return 1; }
    on_start_end() { echo 'unexpected end hook'; }

    When call launch_with_blocked_write_and_show_kill_log

    The status should be failure
    The stderr should eq 'lumos: Cannot write the session state.'
    The line 1 of output should match pattern '-TERM %[1-9]* state=999999'
    The line 2 of output should eq 'lock=absent'
    The contents of file "$(state_file)" should eq "${old_record}"
  End

  It 'does not signal the recorded job after it is reaped during publication'
    mock_kill
    start_caffeinate() {
      (
        while [[ ! -e "${LUMOS_TEST_DIRECTORY}/reap-child" ]]; do /bin/sleep 0.02; done
      ) &
      export LUMOS_FAKE_PID=$!
    }
    write_private_state() {
      touch "${LUMOS_TEST_DIRECTORY}/reap-child"
      wait "${LUMOS_FAKE_PID}"
      export LUMOS_FAKE_COMMAND='foreign process'
      return 1
    }
    attempt_rollback_after_reaping() {
      local status=0
      launch_with_blocked_write_and_show_kill_log || status=$?
      LUMOS_FAKE_PID=""
      return "${status}"
    }

    When call attempt_rollback_after_reaping

    The status should be failure
    The stderr should eq 'lumos: Cannot write the session state.'
    The output should eq 'lock=absent'
    The path "${LUMOS_KILL_LOG}" should not be exist
  End

  It 'rolls back the owned new job even when it reused the predecessor PID'
    use_live_caffeinate
    start_caffeinate
    old_record="${LUMOS_FAKE_PID} timed ${LUMOS_FAKE_NOW} -i"$'\n'start
    write_session_state "${old_record}"
    start_caffeinate() { :; }
    write_private_state() { return 1; }
    fail_reused_pid_and_check_job() {
      local status=0
      launch timed $((LUMOS_FAKE_NOW + 300)) -i || status=$?
      for _ in {1..100}; do
        command kill -0 "${LUMOS_FAKE_PID}" 2> /dev/null || break
        /bin/sleep 0.02
      done
      if ! command kill -0 "${LUMOS_FAKE_PID}" 2> /dev/null; then
        wait "${LUMOS_FAKE_PID}"
        echo 'new assertion terminated'
      fi
      return "${status}"
    }

    When call fail_reused_pid_and_check_job

    The status should be failure
    The stderr should eq 'lumos: Cannot write the session state.'
    The output should eq 'new assertion terminated'
    The contents of file "$(state_file)" should eq "${old_record}"
  End

  It 'removes its partial staging write so the same shell can retry'
    write_session_state '999999 watch 4242 -i'$'\n'watch
    retry_partial_publication() {
      local file status=0
      file="$(state_file)"
      printf() {
        if [[ $# -eq 3 && "$1" == '%s\n' && "$2" == '999998 watch 4243 -i' ]]; then
          builtin printf 'partial'
          return 1
        fi
        builtin printf "$@"
      }
      write_private_state "${file}" '999998 watch 4243 -i' watch || status=$?
      unset -f printf
      echo "first write=${status}"
      cat "${file}"
      [[ ! -e "${file}.$$" ]] && echo 'staging removed'
      write_private_state "${file}" '999998 watch 4243 -i' watch
      cat "${file}"
    }

    When call retry_partial_publication

    The status should be success
    The line 1 of output should eq 'first write=1'
    The line 2 of output should eq '999999 watch 4242 -i'
    The line 3 of output should eq 'watch'
    The line 4 of output should eq 'staging removed'
    The line 5 of output should eq '999998 watch 4243 -i'
    The line 6 of output should eq 'watch'
  End

  It 'leaves a pre-existing staging symlink and its target untouched'
    write_session_state '999999 watch 4242 -i'$'\n'watch
    target="${LUMOS_TEST_DIRECTORY}/existing-staging-target"
    echo untouched > "${target}"
    ln -s "${target}" "$(state_file).$$"

    When call write_private_state "$(state_file)" '999998 watch 4243 -i' watch

    The status should be failure
    The path "$(state_file).$$" should be exist
    The contents of file "${target}" should eq 'untouched'
    The contents of file "$(state_file)" should eq '999999 watch 4242 -i'$'\n'watch
  End

  It 'rechecks the predecessor identity after publication without dropping its hook'
    spawn_fake_process
    write_session_state "${LUMOS_FAKE_PID} watch 4242 -i"$'\n'watch
    mock_kill
    on_watch_end() { echo "end:$*"; }
    start_session_end_worker() { export LUMOS_FAKE_COMMAND="foreign process"; }

    When call launch timed $((LUMOS_FAKE_NOW + 300)) -i

    The status should be success
    The output should eq "end:replaced ${LUMOS_FAKE_PID} 4242 start"
    The path "${LUMOS_KILL_LOG}" should not be exist
  End

  It 'does not signal a successor that reused the expired predecessor PID'
    use_live_caffeinate
    start_caffeinate
    write_session_state "${LUMOS_FAKE_PID} timed ${LUMOS_FAKE_NOW} -i"$'\n'start
    mock_kill
    start_caffeinate() { :; }
    on_start_end() { echo "end:$1 $2"; }
    replace_with_reused_pid() {
      launch timed $((LUMOS_FAKE_NOW + 300)) -i
      command kill -0 "${LUMOS_FAKE_PID}"
    }

    When call replace_with_reused_pid

    The status should be success
    The output should eq "end:expired ${LUMOS_FAKE_PID}"
    The path "${LUMOS_KILL_LOG}" should not be exist
  End

  It 'retires the new assertion when the session path is a directory'
    mkdir -p "$(state_file)"
    use_live_caffeinate
    mock_kill
    on_start_start() { echo 'start hook'; }

    When call launch_with_blocked_write_and_show_kill_log

    The status should be failure
    The stderr should eq 'lumos: Cannot write the session state.'
    The line 1 of output should match pattern '-TERM %[1-9]* state='
    The line 2 of output should eq 'lock=absent'
    The path "$(state_file)/session.$$" should not be exist
  End

  It 'leaves a malformed session intact and starts no assertion'
    write_session_state '999999 timed bad -i'

    When call launch timed $((LUMOS_FAKE_NOW + 300)) -i

    The status should be failure
    The stderr should eq 'lumos: Cannot write the session state.'
    The contents of file "$(state_file)" should eq '999999 timed bad -i'
    The path "${LUMOS_CAFFEINATE_LOG}" should not be exist
  End

  It 'waits for a held lock and reads the previous session inside it'
    spawn_fake_process
    mock_kill
    hold_lock_then_write_session
    launch_after_wait_and_show_kill_log() {
      launch timed $((LUMOS_FAKE_NOW + 60)) "-i"
      kill_log
      report_lock
    }

    When call launch_after_wait_and_show_kill_log

    The status should be success
    The line 1 of output should match pattern "-TERM ${LUMOS_FAKE_PID} state=*"
    The line 2 of output should eq 'lock=absent'
  End

  It 'holds the advisory lock while launching'
    mkdir -p "${XDG_STATE_HOME}/lumos"
    launch_over_stale_lock_and_report() {
      # Records the lock at the moment `caffeinate` is started.
      start_caffeinate() {
        report_lock > "${LUMOS_TEST_DIRECTORY}/lock_while_launching"
        : &
      }
      launch timed $((LUMOS_FAKE_NOW + 60)) "-i"
      wait
      report_state_and_kills
      report_lock
      cat "${LUMOS_TEST_DIRECTORY}/lock_while_launching"
    }

    When run strict launch_over_stale_lock_and_report

    The status should be success
    The line 1 of output should eq 'state=present'
    The line 3 of output should eq 'lock=absent'
    The line 4 of output should eq 'lock=present'
  End

  It 'refuses a run while a session is active and releases the lock'
    spawn_fake_process
    write_session_state "${LUMOS_FAKE_PID} timed $((LUMOS_FAKE_NOW + 600)) -i"
    mock_kill
    refuse_run_and_report() {
      local status=0
      launch run 4242 "-i" || status=$?
      head -n 1 "$(state_file)"
      report_state_and_kills
      report_lock
      return "${status}"
    }

    When call refuse_run_and_report

    The status should be failure
    The stderr should eq 'lumos: A session is already active. Run `lumos stop` first.'
    The line 1 of output should eq "${LUMOS_FAKE_PID} timed $((LUMOS_FAKE_NOW + 600)) -i"
    The line 3 of output should eq 'kills=0'
    The line 4 of output should eq 'lock=absent'
  End

  It 'transfers a bedtime automatic-brightness override when adjusting'
    use_live_caffeinate
    start_caffeinate
    previous_pid="${LUMOS_FAKE_PID}"
    write_session_state "${LUMOS_FAKE_PID} timed $((LUMOS_FAKE_NOW + 600)) -i" bedtime
    write_bedtime_snapshot "${LUMOS_FAKE_PID}" $((LUMOS_FAKE_NOW + 600)) enabled - - - -
    mock_kill
    start_session_end_worker() {
      echo "$2 $4" > "${LUMOS_TEST_DIRECTORY}/restorer.log"
    }
    transfer_override_and_report() {
      local state_pid owner restorer_pid restorer_expiry
      command_adjust 10m > /dev/null
      read -r state_pid _ < "$(state_file)"
      read -r owner _ < "$(bedtime_snapshot_file)"
      read -r restorer_pid restorer_expiry < "${LUMOS_TEST_DIRECTORY}/restorer.log"
      [[ "${owner}" == "${state_pid}" ]] && echo 'owner matches state'
      [[ "${restorer_pid}" == "${state_pid}"
        && "${restorer_expiry}" == "$((LUMOS_FAKE_NOW + 1200))" ]] \
        && echo 'restorer matches state'
      kill_log
    }

    When call transfer_override_and_report

    The status should be success
    The line 1 of output should eq 'owner matches state'
    The line 2 of output should eq 'restorer matches state'
    The line 3 of output should match pattern "-TERM ${previous_pid} state=*"
  End

  It 'delivers the previous bedtime end event before adopting an expired override'
    use_live_caffeinate
    start_caffeinate
    previous_pid="${LUMOS_FAKE_PID}"
    write_session_state "${LUMOS_FAKE_PID} timed $((LUMOS_FAKE_NOW - 1)) -i" bedtime
    write_bedtime_snapshot "${LUMOS_FAKE_PID}" $((LUMOS_FAKE_NOW - 1)) enabled - - - -
    mock_kill
    start_session_end_worker() {
      echo "$2 $4" > "${LUMOS_TEST_DIRECTORY}/restorer.log"
    }
    on_bedtime_end() {
      echo "end:$*"
    }
    on_bedtime_start() {
      on_bedtime_transfer "$@"
    }
    transfer_pending_override_and_report() {
      local state_pid owner restorer_pid
      launch timed $((LUMOS_FAKE_NOW + 1200)) "-i" bedtime
      read -r state_pid _ < "$(state_file)"
      read -r owner _ < "$(bedtime_snapshot_file)"
      read -r restorer_pid _ < "${LUMOS_TEST_DIRECTORY}/restorer.log"
      [[ "${owner}" == "${state_pid}" ]] && echo 'owner matches state'
      [[ "${restorer_pid}" == "${state_pid}" ]] && echo 'restorer matches state'
      kill_log
    }

    When call transfer_pending_override_and_report

    The status should be success
    The line 1 of output should eq "end:expired ${previous_pid} $((LUMOS_FAKE_NOW - 1)) bedtime"
    The line 2 of output should eq 'owner matches state'
    The line 3 of output should eq 'restorer matches state'
    The line 4 of output should match pattern "-TERM ${previous_pid} state=*"
  End

  It 'restores a bedtime automatic-brightness override when replacing it'
    spawn_fake_process
    write_session_state "${LUMOS_FAKE_PID} timed $((LUMOS_FAKE_NOW + 600)) -i" bedtime
    write_bedtime_snapshot "${LUMOS_FAKE_PID}" $((LUMOS_FAKE_NOW + 600)) enabled - - - -
    mock_kill
    on_bedtime_end() {
      echo "restore:$*" > "${LUMOS_TEST_DIRECTORY}/restore.log"
    }
    replace_override_and_report() {
      launch timed $((LUMOS_FAKE_NOW + 1200)) "-i"
      cat "${LUMOS_TEST_DIRECTORY}/restore.log"
      kill_log
    }

    When call replace_override_and_report

    The status should be success
    The line 1 of output should eq "restore:replaced ${LUMOS_FAKE_PID} $((LUMOS_FAKE_NOW + 600)) start"
    The line 2 of output should match pattern "-TERM ${LUMOS_FAKE_PID} state=*"
  End

  Describe 'same-command replacement'
    Parameters
      timed start 600 replaced
      timed start 0 expired
      watch watch 600 replaced
    End

    It 'ends the predecessor even when the new session belongs to the same command'
      spawn_fake_process
      write_session_state "${LUMOS_FAKE_PID} $1 $((LUMOS_FAKE_NOW + $3)) -i"$'\n'"$2"
      mock_kill
      on_start_end() { echo "start end:$*"; }
      on_watch_end() { echo "watch end:$*"; }

      When call launch "$1" "$((LUMOS_FAKE_NOW + 1200))" "-i" "$2"

      The status should be success
      The output should eq "$2 end:$4 ${LUMOS_FAKE_PID} $((LUMOS_FAKE_NOW + $3)) $2"
    End
  End

  It 'rejects an adjustment when the session changed after it was read'
    spawn_fake_process
    write_session_state "${LUMOS_FAKE_PID} timed $((LUMOS_FAKE_NOW + 600)) -i"
    reject_raced_adjustment_and_report() {
      local status=0
      launch timed $((LUMOS_FAKE_NOW + 1200)) "-i" "" "999999 timed $((LUMOS_FAKE_NOW + 600)) -i start" \
        || status=$?
      head -n 1 "$(state_file)"
      cat "${LUMOS_CAFFEINATE_LOG}" 2> /dev/null || true
      return "${status}"
    }

    When call reject_raced_adjustment_and_report

    The status should be failure
    The stderr should eq 'lumos: The session changed. Retry the command.'
    The lines of output should eq 1
    The output should eq "${LUMOS_FAKE_PID} timed $((LUMOS_FAKE_NOW + 600)) -i"
  End

  Describe 'when the session record changes with the same PID'
    Parameters
      active
      malformed
    End

    It "rejects the $1 replacement before any launch side effects"
      spawn_fake_process
      write_session_state "${LUMOS_FAKE_PID} timed $((LUMOS_FAKE_NOW + 600)) -i"
      replacement="${LUMOS_TEST_DIRECTORY}/replacement"
      replacement_deadline="$((LUMOS_FAKE_NOW + 1200))"
      if [[ "${1}" == malformed ]]; then replacement_deadline=invalid; fi
      printf '%s\n' "${LUMOS_FAKE_PID} timed ${replacement_deadline} -i" start > "${replacement}"
      lock_function="$(declare -f acquire_lock)"
      eval "acquire_real_lock${lock_function#acquire_lock}"
      acquire_lock() {
        acquire_real_lock || return 1
        cp "${replacement}" "$(state_file)"
      }
      start_caffeinate() {
        printf 'spawned\n' > "${LUMOS_CAFFEINATE_LOG}"
        : &
      }
      mock_kill
      hook_log_file="${LUMOS_TEST_DIRECTORY}/hooks"
      run_session_hook() { touch "${hook_log_file}"; }
      recover_orphaned_bedtime() { touch "${hook_log_file}"; }
      adjust_and_verify_state() {
        trap 'cmp -s "${replacement}" "$(state_file)" || exit 2' EXIT
        command_adjust +10m
      }

      When run strict adjust_and_verify_state

      The status should eq 1
      The stderr should eq 'lumos: The session changed. Retry the command.'
      The output should be blank
      The path "${LUMOS_CAFFEINATE_LOG}" should not be exist
      The path "${LUMOS_KILL_LOG}" should not be exist
      The path "${hook_log_file}" should not be exist
    End
  End

  It 'rejects an adjustment whose matching predecessor has expired'
    spawn_fake_process
    old_record="${LUMOS_FAKE_PID} timed ${LUMOS_FAKE_NOW} -i"$'\n'start
    write_session_state "${old_record}"
    mock_kill
    on_start_transfer() { echo 'unexpected transfer hook'; }
    adjust_expired_session_and_report_lock() {
      local status=0
      launch timed "$((LUMOS_FAKE_NOW + 60))" -i "" "${LUMOS_FAKE_PID} timed ${LUMOS_FAKE_NOW} -i start" || status="${?}"
      report_lock
      return "${status}"
    }

    When call adjust_expired_session_and_report_lock

    The status should eq 1
    The stderr should eq 'lumos: The session changed. Retry the command.'
    The output should eq 'lock=absent'
    The contents of file "$(state_file)" should eq "${old_record}"
    The path "${LUMOS_CAFFEINATE_LOG}" should not be exist
    The path "${LUMOS_KILL_LOG}" should not be exist
  End
End
