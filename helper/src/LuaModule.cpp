#include "Observer.h"
#include <atomic>
#include <cstring>
extern "C" {
#include "lua.h"
#include "lauxlib.h"
}
struct Owner { uint64_t token; };
static std::atomic<uint64_t> sequence{0};
static char owner_metatable;
static Owner* checked(lua_State* L,int index)
{
    if (lua_type(L,index)!=LUA_TUSERDATA || lua_objlen(L,index)!=sizeof(Owner)) return nullptr;
    const int top=lua_gettop(L);
    if (!lua_getmetatable(L,index)) return nullptr;
    lua_pushlightuserdata(L,&owner_metatable);lua_rawget(L,LUA_REGISTRYINDEX);
    const bool valid=lua_rawequal(L,-1,-2)!=0;lua_settop(L,top);
    return valid ? static_cast<Owner*>(lua_touserdata(L,index)) : nullptr;
}
static Owner* owner(lua_State* L)
{
    auto self=checked(L,lua_upvalueindex(1));
    if (!self || !self->token) luaL_error(L,"closed/invalid ZMHelper owner");
    return self;
}
static int result(lua_State* L,bool ok)
{
    lua_pushboolean(L,ok);
    if (ok) return 1;
    const auto state=ZMObserver::Status();lua_pushstring(L,state.message);return 2;
}
static int start(lua_State* L)
{
    return result(L,ZMObserver::Start(owner(L)->token));
}
static int stop(lua_State* L) { return result(L,ZMObserver::Stop(owner(L)->token)); }
#ifdef ZMHELPER_TESTING
static int fail_stop(lua_State* L) {owner(L);ZMObserver::FailNextStop();return 0;}
static int test_owner(lua_State* L) {lua_pushvalue(L,lua_upvalueindex(1));return 1;}
static int test_abandon(lua_State* L) {ZMObserver::Abandon(owner(L)->token);return 0;}
#endif
static int status(lua_State* L)
{
    const auto s=ZMObserver::Status();lua_newtable(L);
    auto flag=[&](const char* key,bool v){lua_pushboolean(L,v);lua_setfield(L,-2,key);};
    auto number=[&](const char* key,double v){lua_pushnumber(L,v);lua_setfield(L,-2,key);};
    flag("active",s.active);flag("hooked",s.hooked);flag("orphaned",s.orphaned);
    number("pid",s.pid);number("creation_high",s.creation_high);number("creation_low",s.creation_low);
    number("api_version",1);
    number("counter",s.counter);number("music_id",s.music_id);number("tick_ms",s.tick_ms);
    number("error_code",s.error);lua_pushstring(L,s.message);lua_setfield(L,-2,"error");return 1;
}
static int finalize(lua_State* L)
{
    const auto self=checked(L,1);
    if (self && self->token) {
        if (!ZMObserver::Stop(self->token)) ZMObserver::Abandon(self->token);
        self->token=0;
    }return 0;
}
extern "C" __declspec(dllexport) int luaopen_zmhelper(lua_State* L)
{
    const auto self=static_cast<Owner*>(lua_newuserdata(L,sizeof(Owner)));
    self->token=++sequence;
    lua_pushlightuserdata(L,&owner_metatable);lua_rawget(L,LUA_REGISTRYINDEX);
    if (lua_isnil(L,-1)) {
        lua_pop(L,1);lua_newtable(L);
        lua_pushcfunction(L,finalize);lua_setfield(L,-2,"__gc");
        lua_pushboolean(L,0);lua_setfield(L,-2,"__metatable");
        lua_pushlightuserdata(L,&owner_metatable);lua_pushvalue(L,-2);lua_rawset(L,LUA_REGISTRYINDEX);
    }
    lua_setmetatable(L,-2);
    const int token=lua_gettop(L);lua_newtable(L);
    const luaL_Reg api[]={{"start",start},{"stop",stop},{"status",status},
#ifdef ZMHELPER_TESTING
        {"test_fail_next_stop",fail_stop},
        {"test_owner",test_owner},
        {"test_abandon",test_abandon},
#endif
        {nullptr,nullptr}};
    for (const luaL_Reg* entry=api;entry->name;++entry)
    { lua_pushvalue(L,token);lua_pushcclosure(L,entry->func,1);lua_setfield(L,-2,entry->name); }
    lua_remove(L,token);return 1;
}
