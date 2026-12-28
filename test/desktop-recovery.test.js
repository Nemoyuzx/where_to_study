import assert from 'node:assert/strict'
import fs from 'node:fs'
import test from 'node:test'
import vm from 'node:vm'
import {assignmentDay,assignmentTime,deadlineMoment} from '../src/course-domain.js'

const app=fs.readFileSync(new URL('../src/App.jsx',import.meta.url),'utf8')
function section(start,end) {
  const from = app.indexOf(start)
  const to = app.indexOf(end,from)
  assert.ok(from >= 0 && to > from)
  return app.slice(from,to)
}

test('local clear distinguishes a pending WebView restart from failures before and after revocation',async()=>{
  const body=section('async function clearAllLocalData()', 'function clearAccountScopedViewState()')
  for (const outcome of ['restart','before','after','clear']) {
    const state={cleared:false,removed:false,reset:false,classroomsRetired:false,updatesPaused:false,updateDataCleared:null,message:''}
    const noop=()=>{}
    const env={
      languageTransition:{cancel:noop},courseDataOwner:{current:{clear:noop}},
      desktopUpdatesSupported:true,setDesktopReleaseLinkError:noop,
      desktopUpdates:{
        pause(){state.updatesPaused=true},
        resume({clear}){state.updatesPaused=false;state.updateDataCleared=clear},
      },
      todayAvailability:{reset(){state.classroomsRetired=true}},
      clearingDataRef:{current:false},
      holidayLoader:{clear(){state.holidayRequestsCleared=true}},
      bundledHolidayYears:()=>({2026:{},2027:{}}),
      setHolidayDataByYear:years=>{state.holidayYears=Object.keys(years)},
      runTask:async (_,action)=>action(),savedCredentialState:{current:{account:'fixture',hasSavedPassword:true}},
      credentialStateRevision:{current:0},localDataClearRevision:{current:0},qmplusFeatureRevision:{current:0},
      setSettings:noop,autoFetchedScheduleKey:{current:''},qmplusFeatureWork:{current:null},
      command:async name=>{
        assert.equal(name,'clear_local_data')
        assert.equal(state.classroomsRetired,true)
        assert.equal(state.holidayRequestsCleared,true)
        assert.equal(env.clearingDataRef.current,true)
        assert.equal(state.updatesPaused,true)
        if (['before','after'].includes(outcome)) throw Object.assign(new Error('failure'),{accountScopeCleared:outcome==='after'})
        return {cleared:true,restart_required:outcome==='restart'}
      },
      startupSettingsToState(){return {}},metadata:{},DEFAULT_SETTINGS:{},setQueryCampusId:noop,
      clearAccountScopedViewState(){state.cleared=true},window:{localStorage:{removeItem(){state.removed=true}}},
      setActivityEditor:noop,setSavedActivity:noop,clearActivities:async()=>{state.activitiesCleared=true},
      setActivityLibrary:library=>assert.equal(library.records.length,0),
      FAVORITE_DEADLINES_STORAGE_KEY:'fixture',setFavoriteDeadlines:noop,setSharingOpen:noop,setSharedDetail:noop,setSharedLibrary:noop,writeShared:items=>assert.equal(items.length,0),colorTheme:{clear(){state.reset=true}},
      setCustomDeadlinesByDate:noop,setCustomDeadlinesErrorByDate:noop,setCustomDeadlinesLoadingDate:noop,
      setMinSeats:noop,setSettingsSaved:noop,setClearConfirmationOpen:noop,t:text=>text,
      setError:message=>{state.message=typeof message==='function'?message(''):message},
    }
    const work=vm.runInNewContext(body+';clearAllLocalData()',env)
    const success=outcome==='clear'||outcome==='restart'
    if(success) await work
    else await assert.rejects(work,/failure/)
    assert.equal(state.classroomsRetired,true)
    assert.equal(Boolean(state.activitiesCleared),success)
    assert.equal(env.clearingDataRef.current,false)
    assert.deepEqual(state.holidayYears,success?['2026','2027']:undefined)
    assert.equal(env.savedCredentialState.current.hasSavedPassword,outcome==='before')
    assert.deepEqual([state.cleared,state.removed,state.reset],[outcome!=='before',success,success])
    assert.deepEqual([state.updatesPaused,state.updateDataCleared],[false,success])
    assert.equal(state.message.includes('重新启动'),outcome==='restart')
  }
})

test('tray responses are discarded after local clear, course edits, unmount or a newer update',async()=>{
  const body=section("const release = listen('schedule:updated'",'\n  }, [])')
  const requests=[],updates=[]
  let event
  const env={isValidAccountScope:s=>s==='scope',localDataClearRevision:{current:0},
    courseEditRevisionRef:{current:0},setSchedule:value=>updates.push(value),
    listen:async (_,callback)=>{event=callback;return ()=>{}},
    command:()=>new Promise(resolve=>requests.push(resolve))}
  const release=vm.runInNewContext('(()=>{let request=0,disposed=false;'+body+'})()',env)
  const notify=()=>event({payload:{account_scope:'scope'}})
  await event({payload:{account_scope:''}})
  const old=notify(),current=notify()
  requests[1]('current');await current
  requests[0]('old');await old
  for(const change of [()=>env.courseEditRevisionRef.current++,()=>env.localDataClearRevision.current++,release]) {
    const pending=notify()
    change()
    requests.at(-1)('stale');await pending
  }
  assert.deepEqual(updates,['current'])
})

test('Beijing deadline dates and clocks stay aligned for fractional UTC and unzoned course times',()=>{
  const body=section('function deadlineClock(', 'function deadlineItemEnabled(')
  const sample='2026-12-31T16:01:02.250Z'
  const clock=vm.runInNewContext(body+';deadlineClock(sample)',{sample,deadlineMoment})
  assert.equal(assignmentDay(sample),'2027-01-01')
  assert.equal(clock,'00:01:02')
  assert.equal(assignmentTime(sample),'2027-01-01 '+clock)
  assert.equal(deadlineMoment(sample).timestamp,deadlineMoment('2027-01-01 00:01:02.250').timestamp)
  assert.equal(deadlineMoment('2026-02-29 00:01'),null)
  assert.equal(vm.runInNewContext(body+';publicDeadlineClock(sample)',{sample}),'16:01')
})

test('opening desktop update notes scrolls to About exactly once without resetting the page', () => {
  const focus = section('function focusDesktopUpdateSettings(', 'function desktopUpdateIsForeground(')
  const reset = app.indexOf('pageContentRef.current?.scrollTo(')
  const start = app.lastIndexOf('useEffect(() => {', reset)
  const end = app.indexOf('}, [activePage, favoriteManagerOpen])', reset)
  assert.ok(start >= 0 && start < reset && end > reset)
  const effect = app.slice(start, end)
  const events = []
  const env = {
    useEffect: fn => fn(),
    desktopUpdateSettingsRequested: { current: true },
    desktopUpdateSettingsRef: { current: {
      focus: options => events.push(['focus', options.preventScroll]),
      scrollIntoView: options => events.push(['about', options.block]),
    } },
    pageContentRef: { current: { scrollTo: options => events.push(['page', options.top]) } },
  }
  const navigate = () => vm.runInNewContext(focus + effect + '})', env)
  navigate()
  assert.deepEqual(events, [['focus', true], ['about', 'start']])
  assert.equal(env.desktopUpdateSettingsRequested.current, false)
  navigate()
  assert.deepEqual(events.at(-1), ['page', 0])
})
