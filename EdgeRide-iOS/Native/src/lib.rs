use std::{ffi::{CStr,c_char},sync::Arc,time::Duration};
use brouter_rs::rd5::rd5_slice::{FileRd5SegmentReader,LazyRd5Provider};
use brouter_rs::{AStarRouter,LookupData,Profile,RouteRequest,RoutingGraph,RoutingOptions};

// Called synchronously with exclusive output storage owned by the Swift caller.
// No pointers are retained beyond the call.
#[no_mangle]
pub unsafe extern "C" fn edge_route(directory:*const c_char, x:f64,y:f64,tx:f64,ty:f64,
    bearing:f64, coordinates:*mut f64, capacity:i32, distance:*mut f64) -> i32 {
    if directory.is_null() || coordinates.is_null() || distance.is_null() || capacity<2 {return -1}
    std::panic::catch_unwind(|| {
        let Ok(dir)=CStr::from_ptr(directory).to_str() else{return -1};
        let Ok(lookups)=LookupData::load_from_file(&format!("{dir}/lookups.dat")) else{return -2};
        let Ok(profile)=Profile::load_from_file(&format!("{dir}/trekking.brf"), &lookups) else{return -2};
        let provider=LazyRd5Provider::new(Arc::new(FileRd5SegmentReader::new(dir)));
        let mut graph=RoutingGraph::with_cell_provider(Arc::new(provider));
        let opts=RoutingOptions {
            start_direction:(0.0..360.0).contains(&bearing).then_some(bearing),
            timeout:Some(Duration::from_secs(25)),
            max_nodes:Some(500_000),
            ..Default::default()
        };
        let result=AStarRouter::new().route(RouteRequest {
            graph:&mut graph, lookups:&lookups, profile:&profile,
            waypoints:&[(x,y),(tx,ty)], options:opts
        });
        let Ok(route)=result else {return -3};
        if route.points.len()>capacity as usize {return -4}
        for (i,p) in route.points.iter().enumerate(){
            *coordinates.add(2*i)=p.lon;
            *coordinates.add(2*i+1)=p.lat;
        }
        *distance=route.total_distance_m;
        route.points.len() as i32
    }).unwrap_or(-5)
}
